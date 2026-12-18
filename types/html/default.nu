# Markdown with its HTML drawn, since only the person and the engine write
# clips (n3 #340).
use ../../markdown.nu [md-html]
{|clip| $clip.text | md-html --trusted }
