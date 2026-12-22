#!/bin/zsh
# Assertions on the rendered status line, using made-up accounts and folders only.
# Usage: zsh tests/run.sh [path/to/statusline.sh]
# Needs zsh, jq and git.
export LC_ALL=en_US.UTF-8
HERE=${0:A:h}
F=${1:-$HERE/../statusline.sh}; F=${F:A}
FX=$HERE/fixtures

# Isolated world: a scratch HOME, cache folder and config, so nothing real is read or written.
W=$(mktemp -d "${TMPDIR:-/tmp}/statusline-test.XXXXXX")
trap 'rm -rf "$W"' EXIT
mkdir -p $W/home $W/tmp $W/bin
export HOME=$W/home TMPDIR=$W/tmp XDG_CONFIG_HOME=$W/xdg
export CLAUDE_CONFIG_DIR=$FX/work CLAUDE_STATUSLINE_CONF=$FX/config.zsh
unset CLAUDE_TASK CLAUDE_CODE_AUTO_COMPACT_WINDOW   # the cap test sets it itself

A=$W/Acme-Shop
T="$A/tickets/2026-10-28 [#42] Coupon-applies-twice"
D="$A/tickets/2026-09-30 [#17] Guest-checkout-email-missing - DONE"
mkdir -p "$T/notes" "$D"

# Plain text for the checks: track cells read as ░ and filled cells as █, colours removed.
strip() { sed -e $'s/\x1b\\[38;2;68;71;90m■/░/g' -e 's/■/█/g' -e $'s/\x1b\\[[0-9;]*m//g'; }
pass=0 fail=0
ok()  { print -r -- "PASS  $1"; ((pass++)); }
bad() { print -r -- "FAIL  $1"; print -r -- "$2" | sed 's/^/      | /'; ((fail++)); }
check() { local name=$1 out=$2; shift 2; if eval "$@"; then ok "$name"; else bad "$name" "$out"; fi; }
line() { print -r -- "$1" | sed -n "${2}p"; }
CAPL=$'\ue0b6' CAPR=$'\ue0b4'

now=$(date +%s)
mk() {  # $1 dir  $2 project  $3 ctx%  $4 5h%  $5 7d%
  jq -n --arg d "$1" --arg p "$2" --argjson c $3 --argjson f $4 --argjson s $5 \
    --argjson a5 $((now + 10320)) --argjson a7 $((now + 129600)) \
    '{model:{display_name:"Opus 5.5"},effort:{level:"high"},session_name:"Checkout refactor",
      workspace:{current_dir:$d,project_dir:$p},
      context_window:{used_percentage:$c,context_window_size:200000},
      rate_limits:{five_hour:{used_percentage:$f,resets_at:$a5},seven_day:{used_percentage:$s,resets_at:$a7}},
      cost:{total_cost_usd:3.12}}'
}
run() { print -r -- "$1" | COLUMNS=$2 "$F"; }

# 1. Wide, inside a subfolder of a ticket: row 1 and row 2, no blank line between.
R=$(run "$(mk "$T/notes" "$A" 65 74 30)" 157); P=$(print -r -- "$R" | strip)
check "wide: 2 lines" "$P" '(( $(print -r -- "$P" | wc -l) == 2 ))'
check "row 1: chip, model · effort, product folder, ticket, session name" "$P" \
  '[[ "$(line "$P" 1)" == "${CAPL}Work${CAPR} │ ◆ Opus 5.5 · high │ Acme-Shop │ #42 Coupon applies twice │ Checkout refactor" ]]'
check "row 2: ctx, 5h with pace and reset, 7d with pace, cost" "$P" \
  '[[ "$(line "$P" 2)" == "ctx ██████░░░░ 65% │ 5h ████│██░░░ 74% ↻ 2h52m │ 7d ███░░░░│░░ 30% │ \$3.12" ]]'
check "exactly one bold run (the chip)" "$R" '(( $(print -r -- "$R" | grep -o $'"'"'\e\\[1m'"'"' | wc -l) == 1 ))'
check "no emoji" "$P" '! print -r -- "$P" | LC_ALL=C grep -q $'"'"'\xf0\x9f'"'"''
check "chip: configured background and text colour, caps in chip colour" "$R" \
  '[[ "$R" == *$'"'"'\e[38;2;10;186;181m\e[0m\e[48;2;10;186;181m\e[38;2;0;0;0m\e[1mWork'"'"'* ]]'
check "dracula: Opus orange, folder purple, ticket number cyan, title foreground, cost green" "$R" \
  '[[ "$R" == *"38;2;255;184;108m◆ Opus 5.5"* && "$R" == *"38;2;189;147;249mAcme-Shop"* && "$R" == *"38;2;139;233;253m#42"* && "$R" == *"38;2;248;248;242mCoupon applies"* && "$R" == *"38;2;80;250;123m\$3.12"* ]]'
check "separators comment grey, track current-line grey, pace marker pink" "$R" \
  '[[ "$R" == *$'"'"'\e[38;2;98;114;164m│'"'"'* && "$R" == *"38;2;68;71;90m■"* && "$R" == *"38;2;255;121;198m│"* ]]'
check "bars are drawn with ■ only; no lines, blocks or shades" "$R" \
  '[[ "$R" == *■* && "$R" != *━* && "$R" != *▆* && "$R" != *█* && "$R" != *░* ]]'
check "gradient: ctx bar has 6 different cell colours, first is the dimmed green" "$R" \
  '(( $(line "$R" 2 | grep -o $'"'"'\e\\[38;2;[0-9;]*m■'"'"' | head -6 | sort -u | wc -l) == 6 )) && [[ "$R" == *"38;2;74;219;113m■"* ]]'
check "percent colour: 65% and 74% yellow, 30% green" "$R" \
  '[[ "$R" == *"38;2;241;250;140m65%"* && "$R" == *"38;2;241;250;140m74%"* && "$R" == *"38;2;80;250;123m30%"* ]]'

# 2. Red from 80%; no reset times below 70%.
R=$(run "$(mk "$T" "$A" 90 30 20)" 157)
check "ctx 90%: percent red" "$R" '[[ "$R" == *"38;2;255;85;85m90%"* ]]'
check "all limits under 70%: no reset time" "$R" '[[ "$R" != *"↻"* ]]'

# 2b. Context label: window size other than 200k, and the over-200k warning.
R=$(run "$(mk "$T" "$A" 40 30 20 | jq -c '.context_window.context_window_size = 1000000')" 157); P=$(print -r -- "$R" | strip)
check "1M window: label reads ctx 1M" "$P" '[[ "$(line "$P" 2)" == "ctx 1M "* ]]'

# An auto-compact cap below the window (CLAUDE_CODE_AUTO_COMPACT_WINDOW): compaction comes at
# the cap, so the label names the cap and the bar fills against it. At or above the window,
# or on a 200k window, nothing changes.
runcap() { print -r -- "$2" | env CLAUDE_CODE_AUTO_COMPACT_WINDOW=$1 COLUMNS=$3 "$F"; }
R=$(runcap 700000 "$(mk "$T" "$A" 27 30 20 | jq -c '.context_window.context_window_size = 1000000')" 157); P=$(print -r -- "$R" | strip)
check "700k cap on a 1M window: label reads ctx 700k, percent is of the cap (27% of 1M = 39%)" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 700k "* && "$(line "$P" 2)" == *" 39% │ 5h "* ]]'
R=$(runcap 2000000 "$(mk "$T" "$A" 40 30 20 | jq -c '.context_window.context_window_size = 1000000')" 157); P=$(print -r -- "$R" | strip)
check "cap at or above the window: label and percent unchanged (ctx 1M 40%)" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 1M "* && "$(line "$P" 2)" == *" 40% │ 5h "* ]]'
R=$(runcap 700000 "$(mk "$T" "$A" 27 30 20)" 157); P=$(print -r -- "$R" | strip)
check "cap on a 200k window: ignored, label stays ctx" "$P" \
  '[[ "$(line "$P" 2)" == "ctx "* && "$(line "$P" 2)" == *" 27% │ 5h "* ]]'
R=$(run "$(mk "$T" "$A" 40 30 20 | jq -c '.exceeds_200k_tokens = true')" 157)
check "over 200k tokens: label turns red and says >200k" "$R" '[[ "$R" == *"38;2;255;85;85mctx >200k"* ]]'
# Past 200k on a bigger limit is the normal state, not a warning: no flag, label not red.
R=$(run "$(mk "$T" "$A" 40 30 20 | jq -c '.context_window.context_window_size = 1000000 | .exceeds_200k_tokens = true')" 157); P=$(print -r -- "$R" | strip)
check "1M window over 200k tokens: no >200k flag, label not red" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 1M "* && "$P" != *">200k"* && "$R" != *"38;2;255;85;85mctx"* ]]'
R=$(runcap 700000 "$(mk "$T" "$A" 27 30 20 | jq -c '.context_window.context_window_size = 1000000 | .exceeds_200k_tokens = true')" 157); P=$(print -r -- "$R" | strip)
check "700k cap over 200k tokens: no >200k flag" "$P" '[[ "$(line "$P" 2)" == "ctx 700k "* && "$P" != *">200k"* ]]'

# 2c. The limit the percent is really of. Claude Code sends the model's full window as the size
# even when it compacts earlier ("auto"), while used_percentage is already of the earlier
# limit. Tokens / percent gives that limit, so the label names it and the percent is untouched.
tok() { mk "$T" "$A" $2 30 20 | jq -c --argjson t $1 --argjson w ${3:-1000000} '.context_window.total_input_tokens = $t | .context_window.context_window_size = $w'; }
for c in "181015 45 400k" "75791 19 400k" "259451 65 400k" "366319 92 400k" "20000 5 400k" "835466 84 1M" "50000 5 1M" "315000 45 700k"; do
  s=(${=c}); P=$(run "$(tok $s[1] $s[2])" 157 | strip)
  check "tokens $s[1] at $s[2]%: label reads ctx $s[3], percent unchanged" "$P" \
    '[[ "$(line "$P" 2)" == "ctx $s[3] "* && "$(line "$P" 2)" == *" $s[2]% │ 5h "* ]]'
done
P=$(run "$(tok 90000 45 200000)" 157 | strip)
check "200k window with tokens: label stays ctx" "$P" '[[ "$(line "$P" 2)" == "ctx "[█░]* ]]'
P=$(run "$(tok 8000 2)" 157 | strip)
check "too little used to tell the limit: no size is claimed" "$P" '[[ "$(line "$P" 2)" == "ctx "[█░]* ]]'
P=$(run "$(tok 0 0)" 157 | strip)
check "0 tokens at 0%: renders, no size is claimed" "$P" '[[ "$(line "$P" 2)" == "ctx "[█░]*" 0% │ 5h "* ]]'
P=$(runcap 400000 "$(tok 181015 45)" 157 | strip)
check "400k cap already in the percent: not scaled a second time" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 400k "* && "$(line "$P" 2)" == *" 45% │ 5h "* ]]'
P=$(runcap 350000 "$(tok 181015 52)" 157 | strip)
check "350k cap already in the percent: label names the exact cap" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 350k "* && "$(line "$P" 2)" == *" 52% │ 5h "* ]]'
P=$(runcap 700000 "$(tok 270000 27)" 157 | strip)
check "700k cap, percent still of the 1M window: scaled to the cap once" "$P" \
  '[[ "$(line "$P" 2)" == "ctx 700k "* && "$(line "$P" 2)" == *" 39% │ 5h "* ]]'
R=$(run "$(tok 259451 65 | jq -c '.exceeds_200k_tokens = true')" 157); P=$(print -r -- "$R" | strip)
check "400k limit over 200k tokens: no >200k flag" "$P" '[[ "$(line "$P" 2)" == "ctx 400k "* && "$P" != *">200k"* ]]'

# 3. Project root: no ticket. Tab opened in the home folder: folder comes from the working folder.
P=$(run "$(mk "$A" "$A" 40 30 20)" 157 | strip)
check "project root: no ticket part" "$P" '[[ "$(line "$P" 1)" == *"│ Acme-Shop │ Checkout refactor" ]]'
P=$(run "$(mk "$A" "$HOME" 40 30 20)" 157 | strip)
check "home as project: folder = Acme-Shop" "$P" '[[ "$P" == *"│ Acme-Shop │"* && "$P" != *"│ home │"* ]]'
P=$(run "$(mk "$T/notes" "$HOME" 40 30 20)" 157 | strip)
check "home as project, inside a ticket: folder = the project above tickets/" "$P" \
  '[[ "$(line "$P" 1)" == *"│ Acme-Shop │ #42 Coupon applies twice │"* ]]'

# 4. A DONE ticket folder shows (done).
P=$(run "$(mk "$D" "$A" 40 30 20)" 157 | strip)
check "done ticket shows (done)" "$P" '[[ "$P" == *"#17 Guest checkout email missing (done)"* ]]'

# 4b. Tab at the project root: the ticket comes from the folder this session claimed.
K=$W/claims; mkdir -p $K
print -r -- '{"session_id":"sess-other","folder":"'"$D"'","claimed_at":"2026-10-28T09:00:00"}' >$K/a.json
print -r -- '{"session_id":"sess-1","folder":"'"$D"'","claimed_at":"2026-10-28T10:00:00"}' >$K/b.json
print -r -- '{"session_id":"sess-1","folder":"'"$T"'","claimed_at":"2026-10-28T11:00:00"}' >$K/c.json
print -r -- 'TICKET_CLAIMS='$K | cat $FX/config.zsh - >$W/claims.zsh
claimed() { print -r -- "$(mk "$1" "$A" 40 30 20)" | jq --arg s "$2" '.session_id=$s' | CLAUDE_STATUSLINE_CONF=$W/claims.zsh COLUMNS=157 "$F" | strip; }
P=$(claimed "$A" sess-1)
check "claim: project root shows this session's newest claimed ticket" "$P" \
  '[[ "$(line "$P" 1)" == *"│ Acme-Shop │ #42 Coupon applies twice │ Checkout refactor" ]]'
P=$(claimed "$A" sess-none)
check "claim: a session with no claim shows no ticket" "$P" '[[ "$(line "$P" 1)" == *"│ Acme-Shop │ Checkout refactor" ]]'
P=$(claimed "$D" sess-1)
check "claim: the working folder wins when it is inside a ticket" "$P" '[[ "$P" == *"#17 Guest checkout email missing (done)"* ]]'
print -r -- '{broken' >$K/d.json
P=$(claimed "$A" sess-1)
check "claim: an unreadable claim file is skipped" "$P" '[[ "$P" == *"│ #42 Coupon applies twice │"* ]]'
P=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | jq '.session_id="sess-1"' | COLUMNS=157 "$F" | strip)
check "claim: TICKET_CLAIMS unset, no ticket at the project root" "$P" '[[ "$(line "$P" 1)" == *"│ Acme-Shop │ Checkout refactor" ]]'

# 5. Every row fits at every width, in at most 3 lines.
for c in 60 72 75 100 157; do
  P=$(run "$(mk "$T/notes" "$A" 65 74 30)" $c | strip)
  w=0; while IFS= read -r l; do ((${(m)#l} > w)) && w=${(m)#l}; done <<<"$P"
  check "COLUMNS=$c: widest row $w <= $((c - 2)), $(print -r -- "$P" | wc -l | tr -d ' ') lines <= 3" "$P" \
    '(( w <= c - 2 && $(print -r -- "$P" | wc -l) <= 3 ))'
done

# 6. Accounts: a second login, an unknown login, no config at all, square chip.
R=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_CONFIG_DIR=$FX/home COLUMNS=157 "$F")
check "home login: its chip colour once, not the work colour" "$R" \
  '(( $(print -r -- "$R" | grep -o "48;2;34;139;34m" | wc -l) == 1 )) && [[ "$R" != *"10;186;181m"* && "$(line "$R" 1 | strip)" == "${CAPL}Home${CAPR} │"* ]]'
R=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_CONFIG_DIR=$FX/other COLUMNS=157 "$F")
check "unknown login: address local part, muted, no chip" "$R" \
  '[[ "$(line "$R" 1)" == $'"'"'\e[38;2;98;114;164msomeone\e[0m'"'"'* && "$R" != *"48;2;"* ]]'
R=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/none.zsh COLUMNS=157 "$F")
check "no config file: still renders, login shown muted" "$R" \
  '[[ "$(line "$R" 1 | strip)" == "work │ ◆ Opus 5.5"* && "$R" != *"48;2;"* ]]'
P=$(print -r -- "$(mk "$T" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/none.zsh COLUMNS=157 "$F" | strip)
check "no config file: ticket parsing is off by default" "$P" '[[ "$P" != *"#42"* && "$P" != *"Coupon"* ]]'
print -r -- "source $FX/config.zsh; PILL=0" >$W/square.zsh
R=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/square.zsh COLUMNS=157 "$F")
check "PILL=0: padded square chip, no Nerd Font caps" "$R" \
  '[[ "$(line "$R" 1 | strip)" == " Work  │"* && "$R" != *$CAPL* ]]'
print -r -- "source $FX/config.zsh; SHOW_ACCOUNT=0" >$W/nochip.zsh
P=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/nochip.zsh COLUMNS=157 "$F" | strip)
check "SHOW_ACCOUNT=0: no chip, row 1 starts at the model" "$P" '[[ "$(line "$P" 1)" == "◆ Opus 5.5 · high │ Acme-Shop │"* && "$P" != *Work* ]]'
print -r -- "SHOW_ACCOUNT=0" >$W/nochip2.zsh
P=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/nochip2.zsh CLAUDE_CONFIG_DIR=$FX/other COLUMNS=157 "$F" | strip)
check "SHOW_ACCOUNT=0 with an unknown login: its name is not shown either" "$P" '[[ "$P" != *someone* && "$(line "$P" 1)" == "◆ Opus 5.5"* ]]'
P=$(print -r -- '{}' | CLAUDE_STATUSLINE_CONF=$W/nochip.zsh COLUMNS=157 "$F" 2>&1 | strip)
check "SHOW_ACCOUNT=0 with empty JSON: no output at all, no error" "$(print -r -- "$P" | od -c)" '[[ -z "$P" ]] && (( $(print -r -- '"'"'{}'"'"' | CLAUDE_STATUSLINE_CONF=$W/nochip.zsh COLUMNS=157 "$F" | wc -c) == 0 ))'
P=$(print -r -- '{"session_name":"Solo"}' | CLAUDE_STATUSLINE_CONF=$W/nochip.zsh COLUMNS=157 "$F" | strip)
check "SHOW_ACCOUNT=0, only a session name: the name alone, no leading separator" "$P" '[[ "$P" == "Solo" ]]'
print -r -- "source $FX/config.zsh; TICKET_PATTERN=''" >$W/noticket.zsh
P=$(print -r -- "$(mk "$T" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/noticket.zsh COLUMNS=157 "$F" | strip)
check "TICKET_PATTERN='': ticket parsing off" "$P" '[[ "$P" != *"#42"* ]]'

# 6b. The shipped example config loads without errors and colours its login.
mkdir -p $W/ex && print -r -- '{"oauthAccount":{"emailAddress":"you@company.example"}}' >$W/ex/.claude.json
E=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=${HERE:h}/config.example.zsh CLAUDE_CONFIG_DIR=$W/ex COLUMNS=157 "$F" 2>&1)
check "config.example.zsh: no errors, Work chip" "$E" \
  '[[ "$E" != *"statusline.sh:"* && "$(line "$E" 1 | strip)" == "${CAPL}Work${CAPR} │"* && "$E" == *"48;2;10;186;181m"* ]]'
sed 's/^# *TICKET_PATTERN=/TICKET_PATTERN=/' ${HERE:h}/config.example.zsh >$W/ex.zsh
P=$(print -r -- "$(mk "$T" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/ex.zsh CLAUDE_CONFIG_DIR=$W/ex COLUMNS=157 "$F" | strip)
check "config.example.zsh: its commented TICKET_PATTERN, switched on, finds the ticket" "$P" '[[ "$P" == *"│ #42 Coupon applies twice │"* ]]'

# 7. Empty input still renders the chip, and nothing else.
P=$(print -r -- '{}' | COLUMNS=157 "$F" | strip)
check "empty JSON: the chip only" "$P" '[[ "$P" == "${CAPL}Work${CAPR}" ]]'

# 8. Git: branch beside the folder; a PR branch shows the PR instead.
G=$W/Acme-Api
git init -q -b main $G && git -C $G -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m init
P=$(run "$(mk "$G" "$G" 40 30 20)" 157 | strip)
check "git: folder · branch" "$P" '[[ "$P" == *"│ Acme-Api · main │"* ]]'
git -C $G checkout -q -b fix/pr-123
rm -f $TMPDIR/claude-statusline-$UID/git-*   # the branch is cached 5s; skip the wait
print -r -- "source $FX/config.zsh; PR_TITLES=0" >$W/nogh.zsh
print -r -- '#!/bin/sh'$'\n''touch "'$W'/gh-called"; echo "Fix coupon stacking"' >$W/bin/gh; chmod +x $W/bin/gh
P=$(print -r -- "$(mk "$G" "$G" 40 30 20)" | PATH=$W/bin:$PATH CLAUDE_STATUSLINE_CONF=$W/nogh.zsh COLUMNS=157 "$F" | strip)
sleep 1
check "PR branch: PR #123 shown, branch hidden" "$P" '[[ "$P" == *"│ Acme-Api │ PR #123 │"* ]]'
check "PR_TITLES=0: gh never called" "$P" '[[ ! -e $W/gh-called ]]'
print -r -- "$(mk "$G" "$G" 40 30 20)" | PATH=$W/bin:$PATH COLUMNS=157 "$F" >/dev/null
for i in {1..20}; do [[ -n "$(cat $TMPDIR/claude-statusline-$UID/pr-*(N) 2>/dev/null)" ]] && break; sleep 0.1; done
P=$(print -r -- "$(mk "$G" "$G" 40 30 20)" | PATH=$W/bin:$PATH COLUMNS=157 "$F" | strip)
check "PR title fetched by gh in the background, shown on the next render" "$P" \
  '[[ -e $W/gh-called && "$P" == *"PR #123 Fix coupon stacking"* ]]'

# 9. Control characters in names never reach the terminal: a folder, ticket or model name
# carrying escape codes (window title, clear screen, C1 CSI) prints as plain text.
ESC=$'\e' BEL=$'\a' CSI1=$'\u009b'
E="$W/Evil${ESC}]0;pwned${BEL}Shop"
ET="$E/tickets/[#9] Bad${ESC}[2J-name"
mkdir -p "$ET"
J=$(mk "$ET" "$E" 40 30 20 | jq --arg m "Opus${ESC}[31m${CSI1}5J" --arg x "x${ESC}[2Jy" \
  '.model.display_name=$m | .effort.level=$x | .agent.name=$x | .vim.mode=$x | .output_style.name=$x | .pr.review_state=$x')
R=$(run "$J" 157)
NOSGR=$(print -r -- "$R" | sed $'s/\x1b\\[[0-9;]*m//g' | tr -d '\n')
check "escape codes in names: only colour codes reach the terminal" "$(print -r -- "$R" | cat -v)" \
  '[[ "$NOSGR" != *[[:cntrl:]]* ]]'
P=$(print -r -- "$R" | strip)
check "escape codes in names: the names still show as text" "$P" \
  '[[ "$P" == *"Evil]0;pwnedShop"* && "$P" == *"#9 Bad[2J name"* && "$P" == *"◆ Opus[31m5J"* ]]'

# 10. Untrusted input and shared folders.
C=$TMPDIR/claude-statusline-$UID
mkdir -p $W/bin2
print -r -- '#!/bin/sh'$'\n''echo "$@" >>"'$W'/gh-args"; echo "Spoofed title"' >$W/bin2/gh; chmod +x $W/bin2/gh
J=$(mk "$A" "$A" 40 30 20 | jq '.pr.number="--web"')
P=$(print -r -- "$J" | PATH=$W/bin2:$PATH COLUMNS=157 "$F" | strip); sleep 0.5
check "pr.number not a number: gh never called, no PR part" "$P" '[[ ! -e $W/gh-args && "$P" != *"--web"* && "$P" != *"PR #"* ]]'

git -C $G checkout -q main
chmod 777 $C; rm -f $C/*(N)
P=$(run "$(mk "$G" "$G" 40 30 20)" 157 | strip)
check "cache folder open to others: nothing written to it, branch still shown" "$P $(ls -A $C)" \
  '[[ -z "$(ls -A $C)" && "$P" == *"│ Acme-Api · main │"* ]]'
chmod 700 $C

mv $C $W/real-cache; mkdir -p $W/elsewhere; ln -s $W/elsewhere $C
P=$(run "$(mk "$G" "$G" 40 30 20)" 157 | strip)
check "cache folder is a symlink: nothing written through it, branch still shown" "$P $(ls -A $W/elsewhere)" \
  '[[ -z "$(ls -A $W/elsewhere)" && "$P" == *"│ Acme-Api · main │"* ]]'
rm $C; mv $W/real-cache $C

cp $FX/config.zsh $W/open.zsh; chmod 666 $W/open.zsh
R=$(print -r -- "$(mk "$A" "$A" 40 30 20)" | CLAUDE_STATUSLINE_CONF=$W/open.zsh COLUMNS=157 "$F")
check "config writable by others: not loaded (no chip colours)" "$(print -r -- "$R" | strip)" '[[ "$R" != *"48;2;"* ]]'

# 11. Cache files live in a private per-user folder.
C=$TMPDIR/claude-statusline-$UID
check "cache folder is $C:t, mode 700" "$(ls -ld $C 2>&1)" '[[ -d $C && $(stat -f %Lp $C 2>/dev/null || stat -c %a $C) == 700 ]]'

# 12. Progress row: Claude's task list for this session, read from <config>/tasks/<session_id>.
CFG=$W/cfg; mkdir -p $CFG; cp $FX/work/.claude.json $CFG/
TK=$CFG/tasks/s-1; mkdir -p $TK
# Pretty-printed with no newline at the end, as Claude Code writes them.
task() { printf '%s' "$(jq -n --arg i $1 --arg s "$2" --arg t "$3" '{id:$i, subject:$t, status:$s}')" >$TK/$1.json; }  # id status subject
for i in 1 2 3 4 5 6; do task $i completed "Done step $i"; done
task 7 in_progress "Review the diff"; task 8 pending "Later"; task 9 pending "Later still"
task 10 deleted "Dropped"; print -r -- '{not json' >$TK/11.json
mks() { mk "$A" "$A" 40 30 20 | jq --arg s "${1:-s-1}" '. + {session_id:$s}'; }
runp() { print -r -- "$1" | CLAUDE_CONFIG_DIR=$CFG COLUMNS=${2:-157} "$F"; }
P=$(runp "$(mks)" | strip)
check "tasks: third row counts done of total, skips unknown status and bad files, names the task in progress" "$P" \
  '(( $(print -r -- "$P" | wc -l) == 3 )) && [[ "$(line "$P" 3)" == "tasks ██████░░░░ 6/9 · Review the diff" ]]'
R=$(runp "$(mks s-2)"); P=$(print -r -- "$R" | strip)
check "tasks: no task list for this session, a dim idle line" "$P" '[[ "$(line "$P" 3)" == "⧗ no helpers running · no task list" ]]'
check "idle line is grey" "$R" '[[ "$R" == *$'"'"'\e[38;2;98;114;164m⧗ no helpers running'"'"'* ]]'
P=$(runp "$(mks ../tasks/s-1)" | strip)
check "tasks: a session id with a path in it reads nothing, even one that leads to a task list" "$P" '(( $(print -r -- "$P" | wc -l) == 2 ))'
print -r -- "source $FX/config.zsh; SHOW_PROGRESS=0" >$W/noprog.zsh
P=$(print -r -- "$(mks)" | CLAUDE_CONFIG_DIR=$CFG CLAUDE_STATUSLINE_CONF=$W/noprog.zsh COLUMNS=157 "$F" | strip)
check "SHOW_PROGRESS=0: no third row" "$P" '(( $(print -r -- "$P" | wc -l) == 2 ))'
task 7 in_progress "Evil${ESC}]0;pwned${BEL}task"
R=$(runp "$(mks)"); NOSGR=$(print -r -- "$R" | sed $'s/\x1b\\[[0-9;]*m//g' | tr -d '\n')
check "tasks: escape codes in a task subject print as text" "$(print -r -- "$R" | cat -v)" \
  '[[ "$NOSGR" != *[[:cntrl:]]* && "$(print -r -- "$R" | strip)" == *"· Evil]0;pwnedtask"* ]]'
task 7 completed "Review the diff"; task 8 completed "Later"; task 9 completed "Later still"
P=$(runp "$(mks)" | strip)
check "tasks: all completed, the idle line" "$P" '[[ "$(line "$P" 3)" == "⧗ no helpers running · no task list" ]]'
task 7 in_progress "Review the diff"; task 8 pending "Later"; task 9 pending "Later still"

# 13. Progress row: helper agents still running in this session, from
# <config>/projects/<project>/<session_id>/subagents/agent-<id>.meta.json and its transcript.
# The estimate is the median of past finished runs of the same type, made in the background.
zmodload zsh/datetime
iso() { TZ=UTC strftime '%Y-%m-%dT%H:%M:%S.000Z' $1; }
agent() {  # $1 session  $2 id  $3 type  $4 start epoch  $5 1 = finished  [$6 end epoch]
  local d=$CFG/projects/-x-Acme-Shop/$1/subagents; mkdir -p $d
  printf '%s' "$(jq -cn --arg t "$3" --argjson f $5 '{agentType:$t, description:"Rate the v8 package"}
    + (if $f == 1 then {finished:true} else {} end)')" >$d/agent-$2.meta.json   # no newline at the end
  print -r -- "{\"type\":\"user\",\"timestamp\":\"$(iso $4)\"}"$'\n'"{\"type\":\"assistant\",\"timestamp\":\"$(iso ${6:-$4})\"}" >$d/agent-$2.jsonl
}
waitest() { local i; for i in {1..50}; do [[ -n "$(cat $C/est-*(N) 2>/dev/null)" && -z "$(find $C -name 'est-*' -empty)" ]] && break; sleep 0.1; done; }
n=$(date +%s)
agent h-1 h1 advisor $((n - 9000)) 1 $((n - 8640)); agent h-1 h2 advisor $((n - 8000)) 1 $((n - 7580))
agent h-1 h3 advisor $((n - 7000)) 1 $((n - 6520)); agent h-1 h4 advisor $((n - 900000)) 1 $((n - 4))
agent h-1 h5 general-purpose $((n - 5000)) 1 $((n - 4900)); agent h-1 h6 general-purpose $((n - 4000)) 1 $((n - 3900))
print -r -- '{not json' >$CFG/projects/-x-Acme-Shop/h-1/subagents/agent-h7.meta.json
rm -f $C/est-*(N)
n=$(date +%s); agent s-1 r1 advisor $((n - 192)) 0
P=$(runp "$(mks)" | strip)
check "helper: before the estimate exists, the running time only" "$P" \
  '[[ "$(line "$P" 3)" == "tasks ██████░░░░ 6/9 · Review the diff │ ⧗ advisor 3m1"[23]"s" ]]'
waitest
P=$(runp "$(mks)" | strip)
check "helper: estimated bar against the median of past runs, outlier left out" "$P" \
  '[[ "$(line "$P" 3)" == "tasks ██████░░░░ 6/9 · Review the diff │ ⧗ advisor ████░░░░░░ ~45% 3m1"[23]"s of ~7m" ]]'
n=$(date +%s); agent s-1 r1 advisor $((n - 540)) 0
R=$(runp "$(mks)"); P=$(print -r -- "$R" | strip)
check "helper: over the estimate, the bar is full and orange" "$P" \
  '[[ "$R" == *"$(repeat 10 printf "\e[38;2;255;184;108m■")"* && "$(line "$P" 3)" == *"⧗ advisor ██████████ 9m0"[01]"s of ~7m" ]]'
P=$(print -r -- "$(mks)" | CLAUDE_CONFIG_DIR=$CFG CLAUDE_STATUSLINE_CONF=$W/noprog.zsh COLUMNS=157 "$F" | strip)
check "SHOW_PROGRESS=0: no helper either" "$P" '(( $(print -r -- "$P" | wc -l) == 2 ))'
P=$(runp "$(mks)" 60 | strip); wide=0
for l in "${(@f)P}"; do ((${(m)#l} > 58)) && wide=1; done
check "helper: a 60-column pane keeps every line within 58 columns" "$P" '((wide == 0 && $(print -r -- "$P" | wc -l) >= 3))'
rm -rf $CFG/projects/-x-Acme-Shop/s-1

n=$(date +%s); agent s-3 g1 general-purpose $((n - 192)) 0
runp "$(mks s-3)" >/dev/null; waitest
P=$(runp "$(mks s-3)" | strip)
check "helper: under 3 past runs of its type, no bar, the running time only" "$P" \
  '[[ "$(line "$P" 3)" == "⧗ general-purpose 3m1"[23]"s" ]]'
rm -rf $CFG/projects/-x-Acme-Shop/s-3

n=$(date +%s); agent s-3 f1 advisor $((n - 300)) 1 $((n - 10))
P=$(runp "$(mks s-3)" | strip)
check "helper: a finished helper is not shown, the idle line instead" "$P" '[[ "$(line "$P" 3)" == "⧗ no helpers running · no task list" ]]'
agent s-3 st1 advisor $((n - 4000)) 0
touch -t $(strftime '%Y%m%d%H%M' $((n - 3600))) $CFG/projects/-x-Acme-Shop/s-3/subagents/agent-st1.jsonl
P=$(runp "$(mks s-3)" | strip)
check "helper: one silent for 30 minutes is not shown, the idle line instead" "$P" '[[ "$(line "$P" 3)" == "⧗ no helpers running · no task list" ]]'

n=$(date +%s); agent s-4 a1 advisor $((n - 192)) 0; agent s-4 a2 advisor $((n - 60)) 0
P=$(runp "$(mks s-4)" | strip)
check "helper: two running, the newest shown, then +1" "$P" \
  '[[ "$(line "$P" 3)" == "⧗ advisor █░░░░░░░░░ ~14% 1m0"[01]"s of ~7m +1" ]]'
P=$(runp "$(mks ../-x-Acme-Shop/s-4)" | strip)
check "helper: a session id with a path in it reads nothing, even one that leads to running helpers" "$P" \
  '(( $(print -r -- "$P" | wc -l) == 2 ))'

agent s-5 z1 advisor $((n + 600)) 0
P=$(runp "$(mks s-5)" | strip)
check "helper: a start time in the future counts as just started" "$P" \
  '[[ "$(line "$P" 3)" == "⧗ advisor ░░░░░░░░░░ ~0% 0s of ~7m" ]]'

print -r -- "---- $pass passed, $fail failed"
((fail == 0))
