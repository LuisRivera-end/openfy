#!/bin/bash
# Runs one stress group on the real app, inspects it with leaks and heap at every checkpoint and judges
# the result with memoria.mjs, bloqueos.mjs and ips.mjs.
#   leaks.sh <Openfy.app> <group> <output folder> [app arguments...]
# LEAKS=0 skips leaks and heap: timing, long and sanitizer runs. Only then do main thread blocks fail the run,
# because stack logging slows the app down. BLOQUEOS=0 never fails on them. LIMIT is the time limit in seconds.
# GEMELO=1 runs first the same system controls in a plain window (<output folder>/gemelo) and discounts their growth.
set -u
app=$1
group=$2
mkdir -p "$3"
out=$(cd "$3" && pwd)
shift 3
scripts=$(cd "$(dirname "$0")" && pwd)
export LEAKS=${LEAKS:-1}
if [ "$LEAKS" != 0 ]; then BLOQUEOS=0; fi
BLOQUEOS=${BLOQUEOS:-1}
now_ms() { perl -MTime::HiRes -e 'printf "%d\n", Time::HiRes::time() * 1000'; }

twin=0
if [ "${GEMELO:-0}" = 1 ]; then
  GEMELO=solo bash "$0" "$app" "gemelo-$group" "$out/gemelo" "$@" || twin=1
fi

touch "$out/inicio"
now_ms > "$out/launch"
if [ "$LEAKS" != 0 ]; then export MallocStackLogging=1; fi
OPENFY_DIAGNOSTICS_OUT="$out" "$app/Contents/MacOS/Openfy" \
  -openfyScreenshots YES -openfyStress "$group" "$@" > "$out/app.log" 2>&1 &
pid=$!
unset MallocStackLogging
# What the main thread does until the window is ready. Only here: sampling slows the start down.
if [ "$group" = acelerada ]; then sample "$pid" 15 -mayDie -file "$out/arranque.txt" > /dev/null 2>&1 & fi
status=0
deadline=$((SECONDS + ${LIMIT:-2400}))
inicio=$SECONDS
muestras=0

while kill -0 "$pid" 2> /dev/null; do
  for file in "$out"/checkpoint-*; do
    [ -e "$file" ] || continue
    name=${file##*/checkpoint-}
    [ -e "$out/ack-$name" ] && continue
    # Regions outside the heap (graphics surfaces, media buffers).
    vmmap -summary "$pid" > "$out/regiones-$name.txt" 2>&1
    # Their sizes tell which surface they belong to.
    vmmap "$pid" 2> /dev/null | grep -E '^(owned unmapped|IOSurface|IOAccelerator)' > "$out/graficos-$name.txt"
    # What the WebKit processes that outlive their page hold. They belong to the system, so only the administrator reads them.
    for web in $(pgrep -f 'com\.apple\.WebKit\.(GPU|WebContent)'); do
      echo "== $(ps -o comm= -p "$web" | sed 's,.*/,,') $web"
      sudo -n vmmap -summary "$web" 2>&1
      if [ "$LEAKS" != 0 ]; then sudo -n heap "$web" 2>&1 | head -60; fi
    done > "$out/web-$name.txt"
    if [ "$LEAKS" != 0 ]; then
      leaks "$pid" > "$out/leaks-$name.txt" 2>&1
      heap "$pid" > "$out/heap-$name.txt" 2>&1
      # Observers that pile up are still reachable, so leaks misses them. Keep where a sample was registered.
      if [ "$name" = extra ]; then
        for class in __NSObserver NSKeyValueDependencyContext; do
          addresses=$(heap -addresses "$class" "$pid" 2> /dev/null | grep -oE '^ *0x[0-9a-f]+' | awk 'NR % 40 == 0' | head -60)
          # shellcheck disable=SC2086
          [ -z "$addresses" ] || malloc_history "$pid" $addresses > "$out/origen-$class.txt" 2>&1
        done
        # Full screen transition windows must not outlive their transition: who holds them and who made them.
        overlays=$(heap -addresses _NSFullScreenTransitionOverlayWindow "$pid" 2> /dev/null | grep -oE '^ *0x[0-9a-f]+' | tail -2)
        for address in $overlays; do
          leaks --traceTree="$address" "$pid" 2>&1 | head -400
          malloc_history "$pid" "$address" 2>&1 | head -40
        done > "$out/transiciones.txt"
      fi
    fi
    # Counting objects stops the app for a moment, which the long session can afford: it tells what grew.
    if [ "$LEAKS" = 0 ] && [ "$group" = larga ]; then heap "$pid" > "$out/heap-$name.txt" 2>&1; fi
    # The stacks of the blocks are addresses, and only the live process can name those of the system.
    if [ "$LEAKS" = 0 ] && [ "$name" = end ]; then
      grep -o '"stacks":\[[^]]*\]' "$out/hangs.jsonl" | grep -oE '[0-9a-f]{9,12}' | sort -u | sed 's/^/0x/' > "$out/direcciones.txt"
      atos -p "$pid" -f "$out/direcciones.txt" > "$out/simbolos.txt" 2>&1
    fi
    # Experiment: who holds the newest copies and where they were made.
    if [ "$name" = end ]; then
      for class in NSCGImageSnapshotRep NSImage '.*RecapSong.*' '.*RecapGroup.*'; do
        heap -addresses "$class" "$pid" 2> /dev/null | grep -oE '^ *0x[0-9a-f]+.*' > "$out/direcciones-${class//[^A-Za-z]/}.txt"
        for address in $(grep -oE '^ *0x[0-9a-f]+' "$out/direcciones-${class//[^A-Za-z]/}.txt" | awk '{a[NR]=$1} END {step=NR>8?NR/8:1; for (i=1;i<=NR;i+=step) print a[int(i)]}'); do
          echo "=== $class $address"
          leaks --traceTree="$address" "$pid" 2>&1 | grep -v '^$' | head -60 | cut -c1-260
          malloc_history "$pid" "$address" 2>&1 | tail -6 | cut -c1-3000
        done >> "$out/retenidas.txt"
      done
    fi
    touch "$out/ack-$name"
  done
  if [ -e "$out/idle-start" ] && [ ! -e "$out/cpu-start" ]; then ps -o time= -p "$pid" > "$out/cpu-start"; fi
  if [ -e "$out/idle-end" ] && [ ! -e "$out/cpu-end" ]; then ps -o time= -p "$pid" > "$out/cpu-end"; fi
  # Experiment: what each region holds along the session.
  if [ "$group" = larga ] && [ "$SECONDS" -gt $((${serie:-$SECONDS} + 300)) ]; then
    serie=$SECONDS
    { echo "== $(now_ms)"; vmmap -summary "$pid" 2> /dev/null; } >> "$out/serie.txt"
  fi
  serie=${serie:-$SECONDS}
  # Stacks of the main thread, to tell where blocks and processor use come from.
  if [ "$LEAKS" = 0 ] && [ "$muestras" -lt 3 ] && [ "$SECONDS" -gt $((inicio + 40 + muestras * 60)) ]; then
    muestras=$((muestras + 1))
    sample "$pid" 20 -mayDie -file "$out/uso-$muestras.txt" > /dev/null 2>&1 &
  fi
  if [ "$SECONDS" -gt "$deadline" ]; then
    echo "error: el grupo $group superó el límite de tiempo"
    sample "$pid" 2 -mayDie > "$out/sample.txt" 2>&1
    kill -9 "$pid"
    status=1
    break
  fi
  sleep 1
done

wait "$pid"
code=$?
if [ "$code" != 0 ]; then
  echo "error: la app terminó con código $code"
  tail -40 "$out/app.log"
  status=1
  # Crash reports are written a while after the process dies.
  sleep 30
fi

# The twin is only measured: the group that uses it judges whether it finished.
if [ "${GEMELO:-0}" = solo ]; then
  rm -f "$out"/ack-*
  exit "$status"
fi
[ "$twin" = 0 ] || status=1

node "$scripts/memoria.mjs" "$out" || status=1
if [ "$BLOQUEOS" = 0 ]; then
  node "$scripts/bloqueos.mjs" "$out" --informativo
else
  node "$scripts/bloqueos.mjs" "$out" || status=1
fi
node "$scripts/ips.mjs" --desde "$out/inicio" --salida "$out/ips" || status=1
# The full heap listings are large and only the counts matter.
rm -f "$out"/ack-*
exit "$status"
