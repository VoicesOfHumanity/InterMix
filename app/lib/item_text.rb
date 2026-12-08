# Converting post text between what the mobile app sends/shows (plain text) and what
# the site stores (html_content). Requested by Roger via the Voices of Humanity app,
# 2026-12-08: paragraph spacing was lost on app posts.
module ItemText
  module_function

  # App message -> html_content. Every non-blank line is its own paragraph, so one
  # Enter and two Enters give the same result: a paragraph gap. (The trade-off: there
  # is no way to make a line break without a gap from the app.)
  # The text is inserted as-is, as before; the site cleans it with sanitizethis on display.
  def paragraphs_html(message)
    message.to_s.gsub(/\r\n?/, "\n").split(/\n+/).map(&:strip).reject(&:empty?)
           .map { |line| "<p>#{line}</p>" }.join("\n")
  end

  # html_content -> plain_content for the app. strip_tags alone runs everything
  # together ("<p>One<br>Two</p><p>Three</p>" became "OneTwoThree"), so turn line
  # breaks into "\n" and block ends into a blank line first.
  def plain(html)
    text = html.to_s.gsub(%r{<br\s*/?>}i, "\n")
               .gsub(%r{</li>}i, "\n")
               .gsub(%r{</(p|div|h[1-6]|blockquote|ul|ol|pre|tr|table)>}i, "\n\n")
    text = ActionController::Base.helpers.strip_tags(text)
    text.gsub(/[ \t]*\n[ \t]*/, "\n").gsub(/\n{3,}/, "\n\n").strip
  end
end
