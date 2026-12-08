# /forum used to 500 for everyone (ForumController#index never set @itemsproc,
# which items/_list reads). Participants are MyISAM-era: clean up explicitly.
require 'rails_helper'

RSpec.describe '/forum', type: :request do
  let!(:participant) do
    p = Participant.new(email: "forum#{rand(1e9).to_i}@example.com",
                        password: 'testtest', password_confirmation: 'testtest')
    p.save!
    p.update_columns(status: 'active', confirmed_at: Time.now)
    p
  end
  let!(:root) do
    i = Item.create!(item_type: 'message', media_type: 'text', posted_by: participant.id, subject: 'Forum root',
                     html_content: '<p>root text</p>', is_first_in_thread: true, posted_to_forum: true,
                     group_id: 0, dialog_id: 0, remote_delivery_done: true)
    i.update_columns(first_in_thread: i.id)
    i
  end
  let!(:reply) do
    Item.create!(item_type: 'message', media_type: 'text', posted_by: participant.id, subject: 'Re: Forum root',
                 html_content: '<p>reply text</p>', is_first_in_thread: false, first_in_thread: root.id,
                 reply_to: root.id, posted_to_forum: true, group_id: 0, dialog_id: 0, remote_delivery_done: true)
  end

  before { login_as(participant, scope: :participant) }

  after do
    Warden.test_reset!
    Item.where(id: [root.id, reply.id]).delete_all
    participant.destroy rescue nil
  end

  %w[flat tree].push('').each do |threads|
    it "renders with threads=#{threads.inspect}" do
      get '/forum', params: { threads: threads, group_id: 0, dialog_id: 0 }
      expect(response).to have_http_status(:ok)
      expect(response.body).to include('Forum root')
      expect(response.body).to include('reply text') if threads == 'flat'
    end
  end

  it "renders with sortby=default instead of putting it in the SQL" do
    get '/forum', params: { threads: 'flat', sortby: 'default', group_id: 0, dialog_id: 0 }
    expect(response).to have_http_status(:ok)
  end
end
