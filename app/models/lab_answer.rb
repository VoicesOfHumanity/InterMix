# An answer in /lab/agree. Since 2026-12-08 every real answer is also a reply post on
# the main site (item_id, see Lab::Posting); the post is the source of truth for the
# text, so edits and moderation in the forum carry through. Demo answers
# (rake lab:demo_seed) have no post.
class LabAnswer < ApplicationRecord
  MAX_LENGTH = 200

  belongs_to :lab_question
  belongs_to :participant, optional: true
  belongs_to :item, optional: true
  has_many :lab_votes, dependent: :delete_all
  has_many :lab_ratings, dependent: :delete_all

  validates :body, presence: true, length: { minimum: 3, maximum: MAX_LENGTH }
  validates :author_kind, inclusion: { in: %w[person ai demo] }

  # Active in the lab, and its post (if any) is still there and not censored
  scope :live, lambda {
    left_joins(:item).where(status: 'active')
                     .where('lab_answers.item_id IS NULL OR (items.id IS NOT NULL AND (items.censored = 0 OR items.censored IS NULL))')
  }

  def ai?
    author_kind == 'ai'
  end

  def body
    return self[:body] unless item
    text = ActionView::Base.full_sanitizer.sanitize(item.html_content.presence || item.short_content.to_s).squish
    text.present? ? CGI.unescapeHTML(text) : self[:body]
  end

  def source_ids
    source_answer_ids.to_s.split(',').map(&:to_i)
  end
end
