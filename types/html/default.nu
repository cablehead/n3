# Markdown with its HTML drawn, since only the person and the clanker write
# documents (n3 #340).
use ../../markdown.nu [md-html]
{|clip| $clip.text | md-html --trusted }
