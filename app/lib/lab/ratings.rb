# Translates /lab/agree picks into the forum's ordinary ratings, so lab answers rank in
# the forum by the same approval/interest numbers the thumbs fill in (agreed with the
# user 2026-12-08, for Roger).
#
# One rating per person per post, as in the forum, from their whole record with that
# answer across rounds:
#   picked every time it was shown to them  -> approval +2, interest 2
#   picked some of the times                -> approval +1, interest 1
#   never picked                            -> nothing (passing over is not disagreeing)
# Interest follows the thumbs rule (|approval|, 4 if they replied to the post, +1 if
# they marked it important). +3 is left to a deliberate thumb in the forum.
#
# Your own forum rating always wins: the lab never touches a rating it did not write,
# and lets go of one it wrote as soon as its values have been changed in the forum.
module Lab
  module Ratings
    module_function

    def approval_for(shown, picked)
      return nil if shown.zero? || picked.zero?
      picked >= shown ? 2 : 1
    end

    # Bring the ratings of one participant in line with their picks on these answers
    def sync!(participant_id, answers)
      return if participant_id.to_i <= 0   # demo voters
      answers = answers.select(&:item_id)
      return if answers.empty?
      counts = LabVote.where(participant_id: participant_id, lab_answer_id: answers.map(&:id))
                      .group(:lab_answer_id, :picked).count
      answers.each do |answer|
        shown = counts.select { |(aid, _), _| aid == answer.id }.values.sum
        picked = counts[[answer.id, true]].to_i
        apply!(participant_id, answer, approval_for(shown, picked))
      end
    end

    def apply!(participant_id, answer, approval)
      item = answer.item or return
      return if item.posted_by == participant_id
      mine = LabRating.find_by(participant_id: participant_id, lab_answer_id: answer.id)
      return if mine&.released

      rating = mine ? Rating.find_by(id: mine.rating_id) : existing_rating(item, participant_id)
      if mine && (!rating || rating.approval.to_i != mine.approval || rating.interest.to_i != mine.interest)
        mine.update!(released: true)   # changed or removed in the forum: theirs now
        return
      end
      return if rating && !mine        # a rating they gave in the forum
      return if approval.nil?          # nothing to say yet

      interest = approval.abs
      interest = 4 if Item.where(posted_by: participant_id, reply_to: item.id).exists?
      interest += 1 if rating&.importance.to_i > 0
      return if mine && mine.approval == approval && mine.interest == interest

      rating ||= Rating.new(item_id: item.id, participant_id: participant_id, rating_type: 'AllRatings',
                            importance: 0, group_id: item.group_id.to_i, dialog_id: item.dialog_id.to_i)
      rating.approval = approval
      rating.interest = interest
      rating.save!
      if mine
        mine.update!(approval: approval, interest: interest)
      else
        LabRating.create!(participant_id: participant_id, lab_answer_id: answer.id, rating_id: rating.id,
                          approval: approval, interest: interest)
      end
      refresh_summary!(item, participant_id)
    end

    def existing_rating(item, participant_id)
      Rating.where(item_id: item.id, participant_id: participant_id, rating_type: 'AllRatings').first
    end

    # The same bookkeeping ItemLib#rateitem does after a thumb vote
    def refresh_summary!(item, participant_id)
      summary = ItemRatingSummary.where(item_id: item.id).first_or_create
      summary.recalculate(false, item.dialog)
      item.approval = summary.app_average
      item.interest = summary.int_average
      item.value = summary.value
      item.controversy = summary.controversy
      item.edit_locked = true if participant_id != item.posted_by
      item.save
    end

    # Writing an answer is commenting on the question: interest 4 on the question post,
    # as ItemsController#create gives a forum reply's parent. Never lowers a rating.
    def answered!(question_item, participant_id)
      return if question_item.posted_by == participant_id
      rating = Rating.where(item_id: question_item.id, participant_id: participant_id, rating_type: 'AllRatings',
                            group_id: question_item.group_id, dialog_id: question_item.dialog_id,
                            dialog_round_id: question_item.dialog_round_id).first_or_initialize
      return if rating.interest.to_i >= 4
      rating.interest = 4
      rating.save
    end
  end
end
