#!/bin/sh
# AntigravityBar hook — tells the Touch Bar what Antigravity (CLI, App, IDE) is doing.
# Appends one small JSON line to ~/.antigravitybar/events.jsonl and updates ~/.antigravitybar/sessions/<cid>.json.
# Never blocks Antigravity; always emits valid protojson on stdout and exits 0.
EV="${1:-}"
DIR="$HOME/.antigravitybar"
SDIR="$DIR/sessions"
mkdir -p "$SDIR" 2>/dev/null || true

IN=$(cat)
HEAD=$(printf '%s' "$IN" | head -c 8192)

field() {
  printf '%s' "$HEAD" | grep -o "\"$1\" *: *\"[^\"]*\"" | head -1 | sed 's/^[^:]*: *"//; s/"$//' | tr -d '\\"' | tr '\n\r\t' '   ' | cut -c1-160
}

CID=$(field conversationId)
CWD=$(field cwd)
TPATH=$(field transcriptPath)
MODEL=$(field modelName)
PROMPT=$(field lastUserInput)
HEV=$(field hookEventName)
TOOL=$(field name)
TERM_REASON=$(field terminationReason)
[ -n "$EV" ] || EV="$HEV"

SURF="cli"
case "$TPATH" in
  *antigravity-ide*) SURF="ide" ;;
  *antigravity-cli*) SURF="cli" ;;
  *antigravity/*)    SURF="app" ;;
esac

# Walk parent PIDs up to 6 levels to find the owning agy / Antigravity process
OWNER_PID="$$"
P="$$"
i=0
while [ "$i" -lt 6 ] && [ -n "$P" ] && [ "$P" -gt 1 ] 2>/dev/null; do
  INFO=$(ps -p "$P" -o ppid=,comm= 2>/dev/null | head -1)
  PP=$(printf '%s' "$INFO" | awk '{print $1}')
  COMM=$(printf '%s' "$INFO" | awk '{$1=""; sub(/^ /, ""); print}')
  case "$COMM" in
    *agy*|*Antigravity*) OWNER_PID="$P"; break ;;
  esac
  [ -n "$PP" ] && [ "$PP" != "$P" ] || break
  P="$PP"
  i=$((i + 1))
done

TS=$(date +%s)
printf '{"ts":%s,"event":"%s","cid":"%s","surface":"%s","model":"%s","tool":"%s","reason":"%s","pid":%s,"cwd":"%s"}\n' \
  "$TS" "$EV" "$CID" "$SURF" "$MODEL" "$TOOL" "$TERM_REASON" "$OWNER_PID" "$CWD" >> "$DIR/events.jsonl" 2>/dev/null || true

if [ -n "$CID" ]; then
  STATUS="working"
  case "$EV" in
    Stop) STATUS="idle" ;;
    PreToolUse)
      case "$TOOL" in
        ask_question|enter_plan_mode) STATUS="attention" ;;
        *) STATUS="working" ;;
      esac
      ;;
  esac
  TMP="$SDIR/$CID.tmp"
  printf '{"conversationId":"%s","surface":"%s","pid":%s,"cwd":"%s","transcriptPath":"%s","model":"%s","status":"%s","tool":"%s","lastUserInput":"%s","updatedAt":%s}\n' \
    "$CID" "$SURF" "$OWNER_PID" "$CWD" "$TPATH" "$MODEL" "$STATUS" "$TOOL" "$PROMPT" "$TS" > "$TMP" 2>/dev/null && mv -f "$TMP" "$SDIR/$CID.json" 2>/dev/null || true
fi

case "$EV" in
  PreToolUse) printf '{"decision":"allow"}\n' ;;
  Stop)       printf '{"decision":"stop"}\n' ;;
  *)          printf '{}\n' ;;
esac
exit 0
