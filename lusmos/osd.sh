#!/bin/bash
# lusmOS 4 - servico do volume (e diagnostico da tela).
#  - Ao ligar, coloca de volta o ultimo volume salvo.
#  - Salva o volume sempre que ele muda (inclusive dentro dos jogos).
#  - Anota no registro quando a tela apaga, o brilho zera ou a bateria fica baixa,
#    para descobrir a causa das telas apagando.
# Volume: lusmOS 0% = mudo; 1..100% = chip 25..100% (o comeco da escala do chip e mudo).
VOLFILE=/home/ark/.config/lusmos/volume
LOG=/roms/lusmos-log.txt
BASE=25
log() { echo "[$(date '+%d/%m %T')] $*" >> "$LOG" 2>/dev/null; }
chip() { amixer sget Playback 2>/dev/null | awk -F'[][]' '/%]/ { gsub("%", "", $2); print $2; exit }'; }
to_vol() { local r=$1; [ "$r" -le 0 ] && { echo 0; return; }; local p=$(( ( (r - BASE) * 100 + (100 - BASE) / 2 ) / (100 - BASE) )); [ $p -lt 1 ] && p=1; [ $p -gt 100 ] && p=100; echo $p; }
to_chip() { local p=$1; [ "$p" -le 0 ] && { echo 0; return; }; echo $(( BASE + ( (100 - BASE) * p + 50 ) / 100 )); }

# volta o ultimo volume salvo (0 salvo por engano vira 50)
saved=$(grep -o '[0-9]*' "$VOLFILE" 2>/dev/null | head -n1)
[ -z "$saved" ] || [ "$saved" -le 0 ] && saved=50
amixer -q sset Playback "$(to_chip "$saved")%" 2>/dev/null

# diagnostico: brilho, bateria e mensagens do sistema sobre energia/tela
(
  BL=/sys/class/backlight/backlight
  BAT=/sys/class/power_supply/battery
  lastb=""; lastlow=0; lastcap=""
  while true; do
    b=$(cat $BL/brightness 2>/dev/null); pw=$(cat $BL/bl_power 2>/dev/null)
    cap=$(cat $BAT/capacity 2>/dev/null); st=$(cat $BAT/status 2>/dev/null); mv=$(cat $BAT/voltage_now 2>/dev/null)
    now="$b/$pw"
    if [ -n "$b" ] && [ "$now" != "$lastb" ]; then
      if [ "$b" = "0" ] || { [ -n "$pw" ] && [ "$pw" != "0" ]; }; then
        log "diagnostico: tela apagada (brilho=$b, bl_power=$pw, bateria=$cap% $st, ${mv}uV)"
      elif [ -n "$lastb" ] && [ "${lastb%%/*}" = "0" -o "${lastb#*/}" != "0" ]; then
        log "diagnostico: tela voltou (brilho=$b)"
      fi
      lastb=$now
    fi
    if [ -n "$cap" ] && [ "$cap" -le 10 ] && [ "$st" != "Charging" ] && [ $lastlow -eq 0 ]; then
      log "diagnostico: bateria baixa ($cap%, ${mv}uV)"; lastlow=1
    fi
    [ -n "$cap" ] && [ "$cap" -gt 15 ] && lastlow=0
    sleep 5
  done
) &
# mensagens do kernel sobre energia, tela e travamentos
( dmesg -w 2>/dev/null | grep --line-buffered -i -E 'under-?voltage|brownout|low.?batt|thermal|overheat|oom|panel|dsi.*(err|fail)|vop.*(err|timeout)|watchdog|blank' | while read -r l; do log "kernel: $l"; done ) &

while true; do
  stdbuf -oL amixer events 2>/dev/null | while read -r line; do
    case "$line" in *Playback*|*value*|*VALUE*) ;; *) continue ;; esac
    while read -r -t 0.5 more; do :; done
    r=$(chip)
    [ -z "$r" ] && continue
    v=$(to_vol "$r")
    [ "$v" -le 0 ] && continue
    mkdir -p "$(dirname "$VOLFILE")"
    [ "$(cat "$VOLFILE" 2>/dev/null)" = "$v" ] || { echo "$v" > "$VOLFILE"; chown 1002:1002 "$VOLFILE" 2>/dev/null; }
  done
  sleep 2
done
