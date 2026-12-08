# Posts from the mobile app lost their paragraph spacing (Roger, via the Voices of
# Humanity app, 2026-12-08):
#   - create_api turned one Enter into a bare <br />, so only two Enters gave a gap
#   - the item/list APIs built plain_content with strip_tags alone, which ran lines
#     together ("test post<br /><br />#tag" came back as "test post#tag")
# NOTE: items/participants are MyISAM and do not roll back, so clean up explicitly.
require 'rails_helper'

RSpec.describe 'app post paragraphs', type: :request do
  describe ItemText do
    it 'makes every non-blank line a paragraph, so one Enter and two Enters match' do
      expect(ItemText.paragraphs_html("One\nTwo")).to eq("<p>One</p>\n<p>Two</p>")
      expect(ItemText.paragraphs_html("One\r\n\r\n\nTwo  \n")).to eq("<p>One</p>\n<p>Two</p>")
      expect(ItemText.paragraphs_html('')).to eq('')
    end

    it 'keeps line and paragraph breaks in plain text' do
      expect(ItemText.plain("<p>Line one<br />Line two<br /><br />Para two</p>")).to eq("Line one\nLine two\n\nPara two")
      expect(ItemText.plain("<p>One</p><p>Two</p>")).to eq("One\n\nTwo")
      expect(ItemText.plain("<p>One</p>\r\n\r\n<p>Two</p>\r\n")).to eq("One\n\nTwo")   # CKEditor web posts
      expect(ItemText.plain("<ul><li>a</li><li>b</li></ul><p>c</p>")).to eq("a\nb\n\nc")
      expect(ItemText.plain(nil)).to eq('')
    end
  end

  describe 'posting from the app and reading it back' do
    let!(:cleanup) { [] }
    let!(:author) do
      p = Participant.create!(first_name: 'App', last_name: 'Poster',
                              email: "apppost_#{rand(1e12).to_i}@example.com", password: 'password1')
      p.update_columns(status: 'active', confirmed_at: Time.now, authentication_token: SecureRandom.hex(10))
      cleanup << p
      p.reload
    end

    after do
      Warden.test_reset!
      Item.where(posted_by: author.id).delete_all
      cleanup.each { |r| r.destroy rescue nil }
    end

    it 'stores one Enter as a new paragraph and gives the app blank lines between paragraphs' do
      post '/items/create_api', params: { user_id: author.id, auth_token: author.authentication_token,
                                          subject: 'Spacing', message: "First paragraph.\nSecond paragraph.\n\nThird.\n#mytag",
                                          reply_to: 0, geo_level_num: 0 }
      item = Item.where(posted_by: author.id).last
      expect(item).to be_present, response.body[0, 300]
      expect(item.html_content).to eq("<p>First paragraph.</p>\n<p>Second paragraph.</p>\n<p>Third.</p>\n<p>#mytag</p>")

      Warden.test_reset!
      login_as(author, scope: :participant)
      get "/items/#{item.id}/item_api"
      expect(response.status).to eq(200)
      expect(JSON.parse(response.body)['plain_content']).to eq("First paragraph.\n\nSecond paragraph.\n\nThird.\n\n#mytag")
    end
  end
end
