# Stop phrase punctuation, 17 December 2026

The old trimmer treated a comma as permission to delete the next straight quote, even when it closed the dictation. It also left a quote after a full stop when the quote opened the command.

The new rule keeps the punctuation before the command, including bare commas and dashes. A closing quote after the command can match one opening quote. Without a matching quote, a straight quote must directly introduce the command after whitespace or an opening delimiter. This changes trimming only, including on retry. The tests cover the examples from #421 and #423.
