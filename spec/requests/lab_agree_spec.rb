# The /lab/agree experiment: pick-two flow, tallies, the cross-group score, and the
# AI hooks (with a fake provider - no network).
# NOTE: participants are MyISAM-era tables that do not roll back; clean up explicitly.
require 'rails_helper'

RSpec.describe '/lab/agree', type: :request do
  let!(:cleanup) { [] }
  let!(:host) do
    p = Participant.new(email: "labhost#{rand(1e9).to_i}@example.com",
                        password: 'testtest', password_confirmation: 'testtest')
    p.save!
    p.update_columns(status: 'active', confirmed_at: Time.now)
    cleanup << p
    p
  end
  let!(:question) do
    q = LabQuestion.create!(title: "Test question #{rand(1e9).to_i}", intro: 'An intro', synth_every: 3)
    Lab::Posting.question!(q, posted_by: host.id)
    q
  end
  let!(:answers) do
    %w[Alpha Bravo Charlie Delta Echo Foxtrot].map do |w|
      question.lab_answers.create!(body: "#{w} answer", author_kind: 'demo')
    end
  end
  let!(:participant) do
    p = Participant.new(email: "lab#{rand(1e9).to_i}@example.com",
                        password: 'testtest', password_confirmation: 'testtest')
    p.save!
    p.update_columns(status: 'active', confirmed_at: Time.now)
    MetamapNodeParticipant.create!(participant_id: p.id, metamap_id: 3, metamap_node_id: 208)
    MetamapNodeParticipant.create!(participant_id: p.id, metamap_id: 5, metamap_node_id: 405)
    cleanup << p
    p
  end

  after do
    Warden.test_reset!
    Lab::Ai.provider = nil
    MetamapNodeParticipant.where(participant_id: participant.id).delete_all
    item_ids = [question.item_id] + question.lab_answers.pluck(:item_id)
    LabRating.where(lab_answer_id: question.lab_answers.select(:id)).delete_all
    Rating.where(item_id: item_ids).delete_all
    ItemRatingSummary.where(item_id: item_ids).delete_all
    Item.where(id: item_ids).delete_all
    question.destroy
    cleanup.each { |r| r.destroy rescue nil }
  end

  def vote(n, picks:, gender: nil, generation: nil, region: nil)
    n.times do
      token = SecureRandom.hex(12)
      answers.first(5).each do |a|
        LabVote.create!(lab_question: question, lab_answer: a, participant_id: -rand(1e6).to_i, demo: true,
                        round_token: token, picked: picks.include?(a.body),
                        gender_id: gender, generation_id: generation, region: region)
      end
    end
  end

  describe 'without signing in' do
    it 'shows the question list, a teaser and public results' do
      get '/lab/agree'
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(question.title)

      get "/lab/agree/#{question.id}"
      expect(response.body).to include('Sign in to take part')

      get "/lab/agree/#{question.id}/results"
      expect(response).to have_http_status(:ok)
    end

    it 'cannot vote' do
      post "/lab/agree/#{question.id}/pick", params: { token: 'x', picked: [answers[0].id] }
      expect(response).to redirect_to("/lab/agree/#{question.id}")
      expect(LabVote.where(lab_question_id: question.id).count).to eq(0)
    end
  end

  describe 'signed in' do
    before { login_as(participant, scope: :participant) }

    it 'shows five answers and records the round with the voter profile' do
      get "/lab/agree/#{question.id}"
      expect(response).to have_http_status(:ok)
      shown = session[:lab_round]['ids']
      expect(shown.size).to eq(5)

      post "/lab/agree/#{question.id}/pick", params: { token: session[:lab_round]['token'], picked: shown.first(2) }
      expect(response).to redirect_to("/lab/agree/#{question.id}/results")

      votes = LabVote.where(lab_question_id: question.id, participant_id: participant.id)
      expect(votes.count).to eq(5)
      expect(votes.where(picked: true).pluck(:lab_answer_id)).to match_array(shown.first(2))
      expect(votes.pluck(:gender_id).uniq).to eq([208])
      expect(votes.pluck(:generation_id).uniq).to eq([405])

      follow_redirect!
      expect(response.body).to include('Your picks')
      expect(response.body).to include('of Women')
    end

    it 'ignores answers that were not shown, a third pick, and stale tokens' do
      get "/lab/agree/#{question.id}"
      round = session[:lab_round]
      hidden = (answers.map(&:id) - round['ids']).first
      post "/lab/agree/#{question.id}/pick", params: { token: round['token'], picked: [hidden] }
      expect(LabVote.where(lab_question_id: question.id).count).to eq(0)

      get "/lab/agree/#{question.id}"
      round = session[:lab_round]
      post "/lab/agree/#{question.id}/pick", params: { token: round['token'], picked: round['ids'].first(3) }
      expect(LabVote.where(lab_question_id: question.id).count).to eq(0)

      post "/lab/agree/#{question.id}/pick", params: { token: 'stale', picked: round['ids'].first(1) }
      expect(LabVote.where(lab_question_id: question.id).count).to eq(0)
    end

    it 'adds an answer with the author profile, never shows it back to its author' do
      post "/lab/agree/#{question.id}/answers", params: { body: 'My own answer' }
      mine = question.lab_answers.find_by(body: 'My own answer')
      expect(mine.participant_id).to eq(participant.id)
      expect(mine.gender_id).to eq(208)
      20.times do
        expect(Lab::Picker.new(question, participant).pick.map(&:id)).not_to include(mine.id)
      end
    end

    it 'posts the answer as an ordinary reply to the question post, kept out of mail and federation' do
      post "/lab/agree/#{question.id}/answers", params: { body: 'Fish & chips <for all>' }
      mine = question.lab_answers.order(:id).last
      item = mine.item
      expect(item).to be_present
      expect(item.posted_by).to eq(participant.id)
      expect(item.reply_to).to eq(question.item_id)
      expect(item.first_in_thread).to eq(question.item_id)
      expect(item.is_first_in_thread).to be false
      expect(item.posted_to_forum).to be true
      expect(item.posted_via).to eq('lab')
      expect(item.remote_delivery_done).to be true
      expect(item.html_content).to eq('<p>Fish &amp; chips &lt;for all&gt;</p>')
      expect(mine.body).to eq('Fish & chips <for all>')
    end

    it 'follows the post: forum edits show, and a censored post leaves the lab' do
      post "/lab/agree/#{question.id}/answers", params: { body: 'First wording' }
      mine = question.lab_answers.order(:id).last
      mine.item.update_columns(html_content: '<p>Second wording</p>')
      expect(mine.reload.body).to eq('Second wording')
      expect(question.live_answers).to include(mine)
      mine.item.update_columns(censored: true)
      expect(question.live_answers).not_to include(mine)
      mine.item.delete
      expect(question.live_answers).not_to include(mine)
    end

    it 'leaves lab posts out of the ActivityPub outbox query' do
      post "/lab/agree/#{question.id}/answers", params: { body: 'Not for the fediverse' }
      ids = Item.where(posted_by: participant.id).where("posted_via IS NULL OR posted_via <> 'lab'").pluck(:id)
      expect(ids).not_to include(question.lab_answers.order(:id).last.item_id)
    end

    it 'offers the existing answer when the AI calls it a duplicate, and keeps it if insisted' do
      fake = Object.new
      def fake.json(**) = { 'duplicate_of_id' => LabAnswer.find_by(body: 'Alpha answer').id, 'reason' => 'Same idea.' }
      Lab::Ai.provider = fake

      post "/lab/agree/#{question.id}/answers", params: { body: 'alpha, basically' }
      expect(response.body).to include('Someone may have said this already')
      expect(question.lab_answers.where(body: 'alpha, basically')).not_to exist

      post "/lab/agree/#{question.id}/answers", params: { body: 'alpha, basically', confirm: '1' }
      expect(question.lab_answers.where(body: 'alpha, basically')).to exist
    end
  end

  describe 'with few answers from other people' do
    before do
      login_as(participant, scope: :participant)
      answers.drop(1).each(&:delete)                     # leave one demo answer (Alpha)
      Lab::Posting.answer!(question, body: 'Mine, not shown to me', participant_id: participant.id, author_kind: 'person')
    end

    it 'does not ask for a vote with only one answer to choose from, and lists your own' do
      get "/lab/agree/#{question.id}"
      expect(response.body).to include("only one answer from someone else")
      expect(response.body).to include('Alpha answer')
      expect(response.body).to include('Your answers')
      expect(response.body).to include('Mine, not shown to me')
      expect(response.body).not_to include('id="pickform"')
      expect(session[:lab_round]).to be_nil
    end

    it 'asks for one pick out of two, and refuses both' do
      question.lab_answers.create!(body: 'Bravo again', author_kind: 'demo')
      get "/lab/agree/#{question.id}"
      expect(response.body).to include('Which do you agree with more?')
      expect(response.body).not_to include('Show me others')
      round = session[:lab_round]
      expect(round['ids'].size).to eq(2)
      post "/lab/agree/#{question.id}/pick", params: { token: round['token'], picked: round['ids'] }
      expect(LabVote.where(lab_question_id: question.id).count).to eq(0)
      post "/lab/agree/#{question.id}/pick", params: { token: round['token'], picked: round['ids'].first(1) }
      expect(LabVote.where(lab_question_id: question.id, picked: true).count).to eq(1)
    end
  end

  describe Lab::Tally do
    it 'ranks the answer every group picks above one only a single group loves' do
      # Alpha: picked by both genders. Bravo: loved by men, ignored by women.
      vote(10, picks: ['Alpha answer', 'Bravo answer'], gender: 207)
      vote(10, picks: ['Alpha answer', 'Charlie answer'], gender: 208)
      tally = Lab::Tally.new(question)
      alpha = tally.row_for(answers[0].id)
      bravo = tally.row_for(answers[1].id)
      expect(alpha.groups[:gender]['Men'].rate).to eq(1.0)
      expect(bravo.groups[:gender]['Women'].rate).to eq(0.0)
      expect(alpha.score).to be > bravo.score
      expect(tally.ranked.first.answer).to eq(answers[0])
    end

    it 'gives no score until two groups have enough votes' do
      vote(Lab::Tally::MIN_SHOWN - 1, picks: ['Alpha answer'], gender: 207)
      expect(Lab::Tally.new(question).row_for(answers[0].id).score).to be_nil
    end
  end

  describe 'picks become forum ratings' do
    let!(:posted) do
      %w[Golf Hotel Juliet].map do |w|
        Lab::Posting.answer!(question, body: "#{w} posted", participant_id: host.id, author_kind: 'person')
      end
    end

    def round(picks, shown: posted)
      token = SecureRandom.hex(12)
      shown.each do |a|
        LabVote.create!(lab_question: question, lab_answer: a, participant_id: participant.id,
                        round_token: token, picked: picks.include?(a))
      end
      Lab::Ratings.sync!(participant.id, shown)
    end

    def rating_on(answer)
      Rating.find_by(item_id: answer.item_id, participant_id: participant.id)
    end

    it 'maps a record of picks onto approval/interest, never negative' do
      expect(Lab::Ratings.approval_for(0, 0)).to be_nil
      expect(Lab::Ratings.approval_for(4, 0)).to be_nil
      expect(Lab::Ratings.approval_for(4, 2)).to eq(1)
      expect(Lab::Ratings.approval_for(3, 3)).to eq(2)
    end

    it 'gives +2 for always picked, +1 for sometimes, nothing for never, and updates the post' do
      golf, hotel, juliet = posted
      round([golf, hotel])
      round([golf])
      expect(rating_on(golf)).to have_attributes(approval: 2, interest: 2, rating_type: 'AllRatings')
      expect(rating_on(hotel)).to have_attributes(approval: 1, interest: 1)
      expect(rating_on(juliet)).to be_nil
      expect(golf.item.reload.approval.to_f).to eq(2.0)
      expect(ItemRatingSummary.find_by(item_id: golf.item_id).app_count).to eq(1)
    end

    it 'leaves a rating given in the forum alone' do
      golf = posted.first
      Rating.create!(item_id: golf.item_id, participant_id: participant.id, rating_type: 'AllRatings',
                     approval: -3, interest: 3, importance: 0)
      round([golf])
      expect(rating_on(golf)).to have_attributes(approval: -3, interest: 3)
      expect(LabRating.where(lab_answer_id: golf.id)).not_to exist
    end

    it 'lets go once the person changes the rating in the forum' do
      golf = posted.first
      round([golf])
      rating_on(golf).update!(approval: 3, interest: 3)   # a thumb click in the forum
      round([])
      expect(rating_on(golf)).to have_attributes(approval: 3, interest: 3)
      expect(LabRating.find_by(lab_answer_id: golf.id)).to be_released
    end

    it 'records picks through the voting page' do
      login_as(participant, scope: :participant)
      choice = posted.first.id
      get "/lab/agree/#{question.id}", params: { include: choice }
      expect(session[:lab_round]['ids']).to include(choice)
      post "/lab/agree/#{question.id}/pick", params: { token: session[:lab_round]['token'], picked: [choice] }
      expect(Rating.find_by(item_id: LabAnswer.find(choice).item_id, participant_id: participant.id).approval).to eq(2)
    end

    it 'gives the question interest 4 when you answer it, as a forum reply does' do
      login_as(participant, scope: :participant)
      post "/lab/agree/#{question.id}/answers", params: { body: 'An answer of mine' }
      expect(Rating.find_by(item_id: question.item_id, participant_id: participant.id).interest).to eq(4)
    end
  end

  describe 'managing questions' do
    let!(:admin) do
      p = Participant.new(email: "labadmin#{rand(1e9).to_i}@example.com",
                          password: 'testtest', password_confirmation: 'testtest')
      p.save!
      p.update_columns(status: 'active', confirmed_at: Time.now, sysadmin: true)
      cleanup << p
      p
    end
    let(:new_title) { "Brand new question #{rand(1e9).to_i}?" }

    after do
      LabQuestion.where(title: new_title).find_each do |q|
        Item.where(id: q.item_id).delete_all
        q.destroy
      end
    end

    it 'lets a sysadmin add a question, which is also a forum post by them' do
      login_as(admin, scope: :participant)
      get lab_index_path
      expect(response.body).to include('Add a question')
      post lab_questions_path, params: { title: "  #{new_title} ", intro: 'Set the scene.' }
      q = LabQuestion.find_by!(title: new_title)
      expect(response).to redirect_to(lab_question_path(q))
      expect(q.active).to be true
      expect(q.position).to be > question.reload.position
      item = q.item
      expect([item.posted_by, item.subject, item.is_first_in_thread, item.posted_via]).to eq([admin.id, new_title, true, 'lab'])
      expect(item.html_content).to eq('<p>Set the scene.</p>')
    end

    it 'refuses short and duplicate titles' do
      login_as(admin, scope: :participant)
      post lab_questions_path, params: { title: 'Hm?' }
      expect(flash[:alert]).to match(/between 5/)
      post lab_questions_path, params: { title: question.title.upcase }
      expect(flash[:alert]).to match(/already/)
      expect(LabQuestion.where(title: 'Hm?')).to be_empty
    end

    it 'does not let others add, hide or move questions, or see the form' do
      login_as(participant, scope: :participant)
      get lab_index_path
      expect(response.body).not_to include('Add a question')
      post lab_questions_path, params: { title: new_title }
      expect(response).to have_http_status(:forbidden)
      post lab_visibility_path(question, active: '0')
      expect(response).to have_http_status(:forbidden)
      post lab_move_path(question, dir: 'up')
      expect(response).to have_http_status(:forbidden)
      expect(LabQuestion.where(title: new_title)).to be_empty
      expect(question.reload.active).to be true
    end

    it 'hides a question from the lab but keeps its forum post, and can show it again' do
      login_as(admin, scope: :participant)
      post lab_visibility_path(question, active: '0')
      expect(question.reload.active).to be false
      expect(Item.find(question.item_id).censored).to be_falsey
      get lab_index_path
      expect(response.body).to include(question.title, 'show again')   # sysadmins still see it

      Warden.test_reset!
      login_as(participant, scope: :participant)
      get lab_index_path
      expect(response.body).not_to include(question.title)
      expect { get lab_question_path(question) }.to raise_error(ActionController::RoutingError)

      Warden.test_reset!
      login_as(admin, scope: :participant)
      post lab_visibility_path(question, active: '1')
      expect(question.reload.active).to be true
    end

    it 'moves questions up and down' do
      login_as(admin, scope: :participant)
      post lab_questions_path, params: { title: new_title }
      added = LabQuestion.find_by!(title: new_title)
      order = -> { LabQuestion.ordered.pluck(:id) }
      before = order.call
      post lab_move_path(added, dir: 'up')
      after_up = order.call
      expect(after_up.index(added.id)).to eq(before.index(added.id) - 1)
      post lab_move_path(added, dir: 'down')
      expect(order.call).to eq(before)
      post lab_move_path(added, dir: 'down')   # already last: nothing happens
      expect(order.call).to eq(before)
    end
  end

  describe 'AI common-ground drafts' do
    it 'claims a drafting slot only every synth_every answers' do
      expect(question.claim_synthesis!).to be true    # 6 demo answers >= 3
      expect(question.claim_synthesis!).to be false   # nothing new since
      3.times { |i| question.lab_answers.create!(body: "new #{i}", author_kind: 'person') }
      expect(question.reload.claim_synthesis!).to be true
    end

    it 'stores the draft as an AI answer, keeping only real source ids' do
      vote(10, picks: ['Alpha answer', 'Bravo answer'], gender: 207)
      vote(10, picks: ['Alpha answer', 'Charlie answer'], gender: 208)
      fake = Object.new
      def fake.json(**) = { 'statement' => '"Shared ground."', 'based_on_ids' => [LabAnswer.find_by(body: 'Alpha answer').id, 999_999_999], 'note' => 'n' }
      Lab::Ai.provider = fake
      draft = Lab::Ai.draft_common_ground(question)
      expect(draft).to be_ai
      expect(draft.body).to eq('Shared ground.')
      expect(draft.source_ids).to eq([answers[0].id])
      ai = Participant.find_by(email: Lab::Posting::AI_EMAIL)
      cleanup << ai
      expect(ai.name).to eq('Common ground (AI draft)')
      expect(ai.no_email).to be true
      expect(draft.item.posted_by).to eq(ai.id)
      expect(draft.item.reply_to).to eq(question.item_id)
    end
  end
end
