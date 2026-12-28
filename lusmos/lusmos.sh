#!/bin/bash
# lusmOS 4 - roda a interface do lusmOS.
# A interface escreve em /tmp/lusmos_next o que deve ser executado
# (jogo, ferramenta, reiniciar ou desligar) e fecha.
# Este script executa e abre a interface de novo.

LUSMOS_DIR=/opt/lusmos
NEXT=/tmp/lusmos_next
LOG=/roms/lusmos-log.txt   # fica no cartao (EASYROMS) para dar para ler no PC

export SDL_ASSERT="always_ignore"
export TERM=linux
export XDG_RUNTIME_DIR=/run/user/$UID/
# As bibliotecas do LOVE (SDL e outras) valem SO para a interface do lusmOS.
# Antes elas eram exportadas para tudo, e os jogos (RetroArch, PPSSPP, ports) abriam
# com a SDL errada: e a causa mais provavel da tela apagando/travando dentro do jogo.
ORIG_LD="$LD_LIBRARY_PATH"
LOVE_LD="/opt/love2d/lib${ORIG_LD:+:$ORIG_LD}"
LOVE_PAD="/opt/love2d/gamecontrollerdb.txt"
unset SDL_GAMECONTROLLERCONFIG_FILE
DIAG=/roms/lusmos-diag.txt

sudo chmod 666 /dev/tty1 2>/dev/null

clear_tty() { printf "\033c" > /dev/tty1 2>/dev/null; }

# diagnostico durante o jogo: a cada 15 s anota temperatura, bateria, memoria e CPU
# e grava no cartao na hora (sync). Se o console travar, a ultima linha mostra como
# ele estava logo antes.
heartbeat() {
  local game="$1" t cap mv mem fq ld
  [ -f "$DIAG" ] && [ "$(stat -c %s "$DIAG" 2>/dev/null || echo 0)" -gt 300000 ] && \
    { tail -c 150000 "$DIAG" > "$DIAG.tmp" && mv -f "$DIAG.tmp" "$DIAG"; }
  echo "[$(date '+%d/%m %T')] inicio do jogo: $game" >> "$DIAG"
  while true; do
    t=$(( $(cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null || echo 0) / 1000 ))
    cap=$(cat /sys/class/power_supply/battery/capacity 2>/dev/null)
    mv=$(( $(cat /sys/class/power_supply/battery/voltage_now 2>/dev/null || echo 0) / 1000 ))
    mem=$(awk '/MemAvailable/ { print int($2/1024) }' /proc/meminfo 2>/dev/null)
    fq=$(( $(cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq 2>/dev/null || echo 0) / 1000 ))
    ld=$(cut -d' ' -f1 /proc/loadavg 2>/dev/null)
    echo "[$(date '+%d/%m %T')] temp=${t}C bateria=${cap}% ${mv}mV memoria_livre=${mem}MB cpu=${fq}MHz carga=$ld" >> "$DIAG"
    sync
    sleep 15
  done
}
log() { echo "[$(date '+%d/%m %T')] $*" >> "$LOG" 2>/dev/null; }

# so pode existir uma copia do lusmOS: fecha qualquer outra que tenha ficado aberta
PIDFILE=/tmp/lusmos.pid
old=$(cat "$PIDFILE" 2>/dev/null)
if [ -n "$old" ] && [ "$old" != "$$" ] && grep -q "lusmos.sh" "/proc/$old/cmdline" 2>/dev/null; then
  kill "$old" 2>/dev/null
fi
echo $$ > "$PIDFILE"
pkill -f "love $LUSMOS_DIR/app" 2>/dev/null

# registro: guarda so o final quando ficar grande
if [ -f "$LOG" ] && [ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 200000 ]; then
  tail -c 100000 "$LOG" > "$LOG.tmp" 2>/dev/null && mv -f "$LOG.tmp" "$LOG"
fi
log "=== lusmOS iniciado (versao $(cat $LUSMOS_DIR/VERSION 2>/dev/null)) pid $$ recuperacao=${LUSMOS_RECOVERY:-0}"

fails=0
while true; do
  rm -f "$NEXT"
  clear_tty
  t0=$(date +%s)
  (cd /opt/love2d && LD_LIBRARY_PATH="$LOVE_LD" SDL_GAMECONTROLLERCONFIG_FILE="$LOVE_PAD" ./love "$LUSMOS_DIR/app") >> "$LOG" 2>&1
  rc=$?
  # a recuperacao so abre uma vez por boot
  unset LUSMOS_RECOVERY

  kind=""
  cmd=""
  if [ -f "$NEXT" ]; then
    kind=$(head -n 1 "$NEXT")
    cmd=$(tail -n +2 "$NEXT")
  fi
  log "interface fechou (codigo $rc, $(( $(date +%s) - t0 ))s): ${kind:-sem comando}"

  case "$kind" in
    game|tool)
      fails=0
      # nada pesado em segundo plano durante o jogo (miniaturas das capas param e voltam depois)
      tp=$(cat /tmp/lusmos_thumbs.pid 2>/dev/null)
      if [ -n "$tp" ]; then pkill -P "$tp" 2>/dev/null; kill "$tp" 2>/dev/null; rm -f /tmp/lusmos_thumbs.pid; fi
      # leituras da interface que ainda estejam rodando tambem param
      pkill -f "/tmp/lusmos_scan_" 2>/dev/null
      clear_tty
      log "$kind: $cmd"
      heartbeat "$cmd" &
      HB=$!
      # o jogo roda com o ambiente original do sistema (sem as bibliotecas do LOVE)
      if [ -n "$ORIG_LD" ]; then env LD_LIBRARY_PATH="$ORIG_LD" bash -c "$cmd"
      else env -u LD_LIBRARY_PATH bash -c "$cmd"; fi
      rc=$?
      kill "$HB" 2>/dev/null
      log "$kind terminou (codigo $rc)"
      echo "[$(date '+%d/%m %T')] fim do jogo (codigo $rc)" >> "$DIAG"; sync
      clear_tty
      ;;
    reboot)
      log "reiniciando"
      sync
      sudo systemctl reboot
      exit 0
      ;;
    poweroff)
      log "desligando"
      sync
      sudo systemctl poweroff
      exit 0
      ;;
    *)
      # a interface fechou com erro: abre de novo; depois de 3 falhas abre a recuperacao
      fails=$((fails + 1))
      [ -f /tmp/lusmos_error.log ] && { cat /tmp/lusmos_error.log >> "$LOG"; rm -f /tmp/lusmos_error.log; }
      if [ $fails -ge 3 ]; then
        fails=0
        export LUSMOS_RECOVERY=1
        rm -f /tmp/lusmos_state.lua
      fi
      sleep 1
      ;;
  esac
done
