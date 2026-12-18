# Markdown, any HTML in it shown as text.
use ../../markdown.nu [md-html]
{|clip| $clip.text | md-html }
