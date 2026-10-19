#!/bin/bash
# Replays the captured transcript of a real `make attack SCENARIO=sqli` run (long lines shortened, URLs dropped).
f="$1"
while IFS= read -r line; do
  printf '%s\n' "$line"
  case "$line" in
    "Alert: "*) sleep 2.5 ;;
    "WafAttackBlocked reached"*) sleep 0.8 ;;
    *) sleep 0.1 ;;
  esac
done < "$f"
