# Terminal capture of `make attack SCENARIO=sqli`. Reproduce: REPLAY_DIR=docs/media/tools vhs docs/media/make-attack.tape (see docs/media/README.md)
Output edge-terminal.gif
Set Shell "bash"
Set FontSize 17
Set Width 1500
Set Height 900
Set Padding 24
Set Theme "Catppuccin Mocha"
Set TypingSpeed 60ms
Set PlaybackSpeed 1

Hide
Type `export PS1='$ ' && cd "$REPLAY_DIR" && clear` Enter
Type "make() { ./replay-attack.sh attack-transcript.txt; }" Enter
Type "clear" Enter
Show

Sleep 500ms
Type "make attack SCENARIO=sqli"
Sleep 300ms
Enter
Sleep 11s
