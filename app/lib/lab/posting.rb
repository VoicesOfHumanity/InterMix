# /lab/agree questions and answers are ordinary posts on the main site, the same way
# the old Smile or Scowl app saved its entries as plain items with its own front end.
#
#   question -> a root post (is_first_in_thread)
#   answer   -> a reply to that root post, by whoever wrote it
#   AI draft -> a reply by the "Common ground (AI draft)" account
#
# They show in the forum, on profiles and through the mobile API like any other post.
# What they do NOT do, by decision (2026-12-08):
#   - federate: remote_delivery_done is set, so script/activitypub_delivery.rb skips
#     them, and the ActivityPub outbox leaves out posted_via 'lab'
#   - get e-mailed: script/mail_send.rb skips posted_via 'lab'
#   - get tweeted: tweeted_user/tweeted_group are set
# Picks are kept in lab_votes and also translated into ordinary ratings on the posts
# (Lab::Ratings); writing an answer gives the question interest 4, like a forum reply.
module Lab
  module Posting
    VIA = 'lab'
    AI_EMAIL = 'common-ground-ai@intermix.invalid'
    AI_FIRST_NAME = 'Common ground'
    AI_LAST_NAME = '(AI draft)'

    module_function

    # The root post for a question, created if it doesn't exist yet
    def question!(question, posted_by:)
      return question.item if question.item
      item = Item.new(common(posted_by).merge(
        subject: question.title,
        short_content: '',            # empty keeps personal_twitter from firing
        html_content: paragraph(question.intro),
        is_first_in_thread: true
      ))
      item.save!
      item.update_columns(first_in_thread: item.id)
      question.update_columns(item_id: item.id)
      Item.invalidate_cache_on_item_change
      item
    end

    # A reply post plus its LabAnswer row. attrs go to the LabAnswer.
    def answer!(question, body:, participant_id:, **attrs)
      root = question.item or raise ArgumentError, "lab question #{question.id} has no post yet (rake lab:link_items)"
      answer = question.lab_answers.new(attrs.merge(body: body, participant_id: participant_id))
      answer.validate!
      item = reply_item(root, participant_id, body)
      item.save!
      answer.item_id = item.id
      answer.save!
      root.update_columns(edit_locked: true) if root.posted_by != participant_id
      Ratings.answered!(root, participant_id) unless answer.ai?
      Item.invalidate_cache_on_item_change
      answer
    end

    # Give an existing (pre-merge) answer its reply post
    def link_answer!(answer)
      return answer.item if answer.item_id
      root = answer.lab_question.item or raise ArgumentError, "lab question #{answer.lab_question_id} has no post yet"
      poster = answer.ai? ? ai_participant!.id : answer.participant_id
      item = reply_item(root, poster, answer[:body])
      item.created_at = answer.created_at
      item.save!
      answer.update_columns(item_id: item.id, participant_id: poster)
      item
    end

    # The account AI drafts are posted by. Can't sign in (random password) and gets no mail.
    def ai_participant!
      Participant.find_by(email: AI_EMAIL) || begin
        pw = SecureRandom.alphanumeric(20)   # the site caps passwords at 20
        p = Participant.new(email: AI_EMAIL, password: pw, password_confirmation: pw,
                            first_name: AI_FIRST_NAME, last_name: AI_LAST_NAME)
        p.skip_confirmation! if p.respond_to?(:skip_confirmation!)
        p.save!
        p.update_columns(status: 'active', no_email: true, no_email_reason: 'lab AI account',
                         confirmed_at: Time.now)
        p
      end
    end

    def ai_participant_id
      Participant.where(email: AI_EMAIL).pick(:id)
    end

    def reply_item(root, posted_by, body)
      Item.new(common(posted_by).merge(
        subject: "Re: #{root.subject}".truncate(255),
        short_content: body,
        html_content: paragraph(body),
        reply_to: root.id,
        is_first_in_thread: false,
        first_in_thread: root.id,
        first_in_thread_group_id: root.first_in_thread_group_id || root.group_id
      ))
    end

    def common(posted_by)
      {
        item_type: 'message',
        media_type: 'text',
        posted_by: posted_by,
        group_id: GLOBAL_GROUP_ID,
        posted_to_forum: true,
        posted_via: VIA,
        remote_delivery_done: true,
        tweeted_user: true,           # keeps script/group_twitter.rb off them too
        tweeted_group: true
      }
    end

    def paragraph(text)
      text.present? ? "<p>#{ERB::Util.html_escape(text)}</p>" : ''
    end
  end
end
