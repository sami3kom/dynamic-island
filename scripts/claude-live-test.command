#!/bin/zsh
# Live test for the island's Claude card. Opens a short Claude Code chat (in a
# throwaway folder) that asks you two questions, then asks to run a command:
# answer both from the island. Needs "Connect to Claude Code" turned on first.
dir=$(mktemp -d /tmp/island-test.XXXXXX)
cd "$dir" || exit 1
echo "Live test in $dir: watch the island."
claude --permission-mode default "This is a live test of the Dynamic Island app. Do exactly this, nothing else:
1) Call the AskUserQuestion tool ONCE with two questions:
   - 'Which fruit should I write?' (header 'Fruit', single choice) with options Apple, Banana, Cherry, each with a short description.
   - 'Which extras?' (header 'Extras', multiSelect true) with options Seeds, Juice, Peel.
2) Then use the Bash tool to run: echo \"<fruit> with <extras>\" > island-test.txt
3) Then use the Bash tool to run: cat island-test.txt
4) Reply with one short line and stop."
