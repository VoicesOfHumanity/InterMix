# /lab/agree joins the main site's content: each question becomes a root post and each
# answer a reply to it (see app/lib/lab/posting.rb). The lab tables stay as the lab's
# own bookkeeping - question settings, AI notes, hide status, and the pick-2-of-5 votes,
# which are a different signal from approval/interest ratings and so are kept apart.
#
# Existing rows are linked to new posts by `rake lab:link_items`, not here: creating
# posts needs a poster and the Item callbacks, which do not belong in a migration.
class LinkLabToItems < ActiveRecord::Migration[8.0]
  def change
    add_column :lab_questions, :item_id, :integer
    add_index  :lab_questions, :item_id, unique: true

    add_column :lab_answers, :item_id, :integer
    add_index  :lab_answers, :item_id, unique: true
  end
end
