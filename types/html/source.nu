# The text as written, escaped.
use ../../markdown.nu [esc-html]
{|clip| $"<pre class=\"source\"><code>($clip.text | esc-html)</code></pre>" }
