#!/usr/bin/env bash
# Hook "Stop": cada vez que Claude termina de responder a una petición, apunta en
# registro/tokens.csv los tokens que ha gastado, llamada a llamada.
#
# Lee el registro interno de la sesión (transcript_path, que Claude Code guarda en
# ~/.claude/projects/...) y el de sus subagentes. Una petición es todo lo que
# ocurre desde un mensaje (tuyo o un aviso de tarea en segundo plano) hasta que
# Claude termina. Cada llamada al modelo se apunta una sola vez, por su id.
#
# Filas del CSV:
#   tipo=llamada            una llamada al modelo de la conversación principal
#   tipo=subagente:<tipo>   una llamada al modelo hecha por un subagente
#   tipo=TOTAL              la suma de la petición, con tu mensaje y la respuesta
set -uo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../.." && pwd)"
REGISTRO="$REPO/registro"
CSV="$REGISTRO/tokens.csv"

mkdir -p "$REGISTRO"
exec 2>>"$REGISTRO/errores.log"

ENTRADA="$(cat)"
TRANSCRIPT="$(printf '%s' "$ENTRADA" | sed -n 's/.*"transcript_path" *: *"\([^"]*\)".*/\1/p')"
SESION="$(printf '%s' "$ENTRADA" | sed -n 's/.*"session_id" *: *"\([^"]*\)".*/\1/p')"
if [ ! -f "$TRANSCRIPT" ]; then
  echo "$(date -Is) no encuentro el transcript: $ENTRADA" >&2
  exit 0
fi

# La petición actual es el último promptId que aparece en la conversación.
# Para apuntar a mano una petición anterior: REGISTRAR_PETICION=<promptId>.
PETICION_ID="${REGISTRAR_PETICION:-$(grep -o '"promptId":"[^"]*"' "$TRANSCRIPT" | tail -n 1 | cut -d'"' -f4)}"
[ -n "$PETICION_ID" ] || exit 0

CABECERA='fecha,hora,sesion,peticion_id,tipo,paso,id_llamada,modelo,accion,entrada,cache_escritura_5m,cache_escritura_1h,cache_lectura,salida,salida_pensamiento,busquedas_web,lecturas_web,total,peticion,respuesta'
[ -s "$CSV" ] || echo "$CABECERA" > "$CSV"

# Lee líneas JSONL y saca, para la petición P, una línea por llamada al modelo:
#   LLAMADA  id  hora_utc  modelo  accion  entrada  cache5m  cache1h  lectura  salida  pensamiento  busquedas  lecturas
# y, si principal=1, también:  PETICION <texto>  y  RESPUESTA <texto>
EXTRAER='
function num(s, clave,    r) {
  if (match(s, "\"" clave "\":[0-9]+")) { r = substr(s, RSTART, RLENGTH); sub(/.*:/, "", r); return r + 0 }
  return 0
}
function cadena(s, clave,    r) {
  if (match(s, "\"" clave "\":\"([^\"\\\\]|\\\\.)*\"")) {
    r = substr(s, RSTART, RLENGTH); sub("^\"" clave "\":\"", "", r); sub(/"$/, "", r); return r
  }
  return ""
}
function limpiar(s) {
  gsub(/\\\\/, "\001", s); gsub(/\\"/, "\"", s); gsub(/\\n/, " ⏎ ", s); gsub(/\\[tr]/, " ", s); gsub(/\001/, "\\", s)
  return s
}
function cortar(s, n) {
  if (length(s) <= n) return s
  s = substr(s, 1, n); sub(/[\300-\377][\200-\277]*$/, "", s); return s "…"
}
function bloque(s,    nombre, entrada, d) {
  if (s ~ /"content":\[\{"type":"(redacted_)?thinking"/) return "pensamiento"
  if (s ~ /"content":\[\{"type":"text"/) return "texto"
  if (s ~ /"content":\[\{"type":"tool_use"/) {
    nombre = cadena(s, "name")
    entrada = substr(s, index(s, "\"input\":{"))
    entrada = substr(entrada, 1, index(entrada, "\"usage\":{"))
    d = (nombre == "AskUserQuestion") ? cadena(entrada, "question") : cadena(entrada, "description")
    if (d == "") d = cadena(entrada, "file_path")
    if (d == "") d = cadena(entrada, "skill")
    if (d == "") d = cadena(entrada, "query")
    if (d == "") d = cadena(entrada, "pattern")
    if (d == "") d = cadena(entrada, "url")
    if (d == "") d = cadena(entrada, "command")
    if (d == "") d = cadena(entrada, "prompt")
    if (index(d, repo "/") == 1) d = substr(d, length(repo) + 2)
    d = cortar(limpiar(d), 90)
    return nombre (d == "" ? "" : ": " d)
  }
  return "otro"
}
BEGIN {
  OFS = "\t"
  orden_ids = "cut -d, -f7 \"" csv "\""
  while ((orden_ids | getline linea) > 0) if (linea ~ /^msg_/) ya[linea] = 1
  close(orden_ids)
}
/"promptId":"/ { match($0, /"promptId":"[^"]*"/); actual = substr($0, RSTART + 12, RLENGTH - 13) }
actual != P { next }
principal && peticion == "" && !/"isMeta":true/ && /"role":"user","content":"/ { peticion = limpiar(cadena($0, "content")) }
principal && peticion == "" && !/"isMeta":true/ && /"role":"user","content":\[\{"type":"text"/ { peticion = limpiar(cadena($0, "text")) }
/"role":"assistant"/ {
  if (!match($0, /"id":"msg_[^"]*"/)) next
  id = substr($0, RSTART + 6, RLENGTH - 7)
  if (id in ya) next
  if (!(id in visto)) { visto[id] = 1; orden[++n] = id; modelo[id] = cadena($0, "model") }
  u = substr($0, index($0, "\"usage\":{"))
  ent[id] = num(u, "input_tokens"); lec[id] = num(u, "cache_read_input_tokens"); esc[id] = num(u, "cache_creation_input_tokens")
  c5[id] = num(u, "ephemeral_5m_input_tokens"); c1[id] = num(u, "ephemeral_1h_input_tokens")
  if (c5[id] + c1[id] != esc[id]) { c5[id] = esc[id]; c1[id] = 0 }
  sal[id] = num(u, "output_tokens"); pen[id] = num(u, "thinking_tokens")
  bus[id] = num(u, "web_search_requests"); web[id] = num(u, "web_fetch_requests")
  hora[id] = cadena(u, "timestamp")
  b = bloque($0)
  accion[id] = accion[id] (accion[id] == "" ? "" : " + ") b
  if (principal && b == "texto") respuesta = respuesta (respuesta == "" ? "" : " ⏎ ") limpiar(cadena($0, "text"))
}
END {
  for (i = 1; i <= n; i++) {
    id = orden[i]
    print "LLAMADA", id, hora[id], modelo[id], accion[id], ent[id], c5[id], c1[id], lec[id], sal[id], pen[id], bus[id], web[id]
  }
  if (principal) { print "PETICION", peticion; print "RESPUESTA", respuesta }
}
'

# Las llamadas ya apuntadas (columna 7 del CSV) no se repiten.
extraer() {  # extraer <archivo.jsonl> <principal 0|1>
  local inicio
  inicio="$(grep -n "\"promptId\":\"$PETICION_ID\"" "$1" | head -n 1 | cut -d: -f1)"
  [ -n "$inicio" ] || return 0
  tail -n "+$inicio" "$1" | awk -v P="$PETICION_ID" -v principal="$2" -v repo="$REPO" -v csv="$CSV" "$EXTRAER"
}

csv() { local s="${1//\"/\"\"}"; printf '"%s"' "$s"; }

FILAS=""
PASO=0
declare -A SUMA=([entrada]=0 [c5]=0 [c1]=0 [lectura]=0 [salida]=0 [pensamiento]=0 [busquedas]=0 [lecturas]=0)
NUM_PRINCIPAL=0
NUM_SUB=0
MODELOS=""
PETICION=""
RESPUESTA=""

apuntar() {  # apuntar <tipo>   (lee registros de extraer por la entrada estándar)
  local tipo="$1" etiqueta id hora modelo accion e c5 c1 l s p b w fecha_hora total
  while IFS=$'\t' read -r etiqueta id hora modelo accion e c5 c1 l s p b w; do
    case "$etiqueta" in
      PETICION)  PETICION="$id" ;;
      RESPUESTA) RESPUESTA="$id" ;;
      LLAMADA)
        PASO=$((PASO + 1))
        fecha_hora="$(date -d "$hora" '+%F,%T' 2>/dev/null || echo ',')"
        total=$((e + c5 + c1 + l + s))
        FILAS+="$fecha_hora,$SESION,$PETICION_ID,$tipo,$PASO,$id,$(csv "$modelo"),$(csv "$accion"),$e,$c5,$c1,$l,$s,$p,$b,$w,$total,,"$'\n'
        SUMA[entrada]=$((SUMA[entrada] + e)); SUMA[c5]=$((SUMA[c5] + c5)); SUMA[c1]=$((SUMA[c1] + c1))
        SUMA[lectura]=$((SUMA[lectura] + l)); SUMA[salida]=$((SUMA[salida] + s)); SUMA[pensamiento]=$((SUMA[pensamiento] + p))
        SUMA[busquedas]=$((SUMA[busquedas] + b)); SUMA[lecturas]=$((SUMA[lecturas] + w))
        case " + $MODELOS + " in *" + $modelo + "*) ;; *) MODELOS="${MODELOS:+$MODELOS + }$modelo" ;; esac
        if [ "$tipo" = llamada ]; then NUM_PRINCIPAL=$((NUM_PRINCIPAL + 1)); else NUM_SUB=$((NUM_SUB + 1)); fi
        ;;
    esac
  done
}

apuntar llamada < <(extraer "$TRANSCRIPT" 1)

SUBAGENTES="${TRANSCRIPT%.jsonl}/subagents"
if [ -d "$SUBAGENTES" ]; then
  for f in "$SUBAGENTES"/*.jsonl; do
    [ -f "$f" ] || continue
    tipo_agente="$(sed -n 's/.*"agentType":"\([^"]*\)".*/\1/p' "${f%.jsonl}.meta.json" 2>/dev/null)"
    apuntar "subagente:${tipo_agente:-desconocido}" < <(extraer "$f" 0)
  done
fi

[ "$PASO" -gt 0 ] || exit 0

TOTAL=$((SUMA[entrada] + SUMA[c5] + SUMA[c1] + SUMA[lectura] + SUMA[salida]))
RESUMEN="$NUM_PRINCIPAL llamadas"
[ "$NUM_SUB" -eq 0 ] || RESUMEN+=" + $NUM_SUB de subagentes"
FILAS+="$(date '+%F,%T'),$SESION,$PETICION_ID,TOTAL,$PASO,,$(csv "$MODELOS"),$(csv "$RESUMEN"),${SUMA[entrada]},${SUMA[c5]},${SUMA[c1]},${SUMA[lectura]},${SUMA[salida]},${SUMA[pensamiento]},${SUMA[busquedas]},${SUMA[lecturas]},$TOTAL,$(csv "$PETICION"),$(csv "$RESPUESTA")"$'\n'

printf '%s' "$FILAS" >> "$CSV"

# El panel (tools/panel) lee el CSV directamente; aquí solo nos aseguramos de que esté encendido.
WEB_SH="$REPO/tools/nginx/web.sh"
if [ -x "$WEB_SH" ] && ! "$WEB_SH" --sitio panel estado | grep -q '^Encendida'; then
  "$WEB_SH" --sitio panel arrancar "$REPO/tools/panel" > /dev/null
fi
exit 0
