#!/usr/bin/env bash
# Orquestador de /proyecto. Todas las decisiones están aquí, en código; Claude solo
# ejecuta estas órdenes y lanza los subagentes que se le indican.
#
# SECUENCIAL: los agentes nunca trabajan en paralelo. Van uno detrás de otro, en el
# orden de `orden` (quien produce algo va antes que quien lo necesita), y cuando un
# agente se rehace, se rehacen también todos los que van detrás de él.
#
# VERSIONES:
#   - Cada agente lleva "version: N" en su cabecera (1, 2, 3…). Súbela al cambiarlo.
#   - El catálogo lista los agentes con su versión.
#   - Cada contrato es proyectos/<nombre>/contrato.v<N>.json y no se cambia nunca.
#     Cambiar un proyecto crea la versión siguiente (desde la web). La vigente es la
#     de número más alto. El trabajo se rehace desde el primer agente (en orden)
#     cuyas respuestas han cambiado; lo que no cambia queda exactamente igual.
#
# Uso (desde la raíz del repositorio):
#   proyecto.sh abrir                  genera el catálogo de agentes y abre la web de requisitos
#   proyecto.sh esperar                espera a que se apruebe un contrato en la web, lo guarda
#                                      en proyectos/<nombre>/contrato.v<N>.json y apaga la web
#   proyecto.sh siguiente <nombre>     dice qué toca ahora (primera línea):
#                                        AGENTE <agente>   + el encargo exacto para ese subagente
#                                        ESPERANDO <agente> el encargo anterior aún no tiene resultado:
#                                                          no se lanza nada más
#                                        LISTO             + la dirección donde ver el resultado
#                                        BLOQUEADO / AGOTADO + el motivo
#   proyecto.sh resultado <nombre> <agente>
#                                      apunta la respuesta del agente (TERMINADO o BLOQUEADO: …),
#                                      pasa su verificador y cuenta el intento. Solo se acepta
#                                      del agente que tiene el encargo pendiente, y la respuesta
#                                      no la da quien ejecuta esto: la guarda el hook SubagentStop
#                                      (orquestador.py) en .trabajo/respuesta al terminar el agente.
#   proyecto.sh cerrar                 apaga la web sin guardar nada
#   proyecto.sh liberar <nombre>       SOLO EL USUARIO, en su terminal: quita un encargo colgado
#                                      (el orquestador lo tiene bloqueado por orquestador.py)
#
# Rastro de cada proyecto: proyectos/<nombre>/traza.csv. Estado interno: proyectos/<nombre>/.trabajo/
# (hecho-<agente>: el agente está terminado; intentos-<agente>; errores-<agente>.txt;
#  encargado: el agente que tiene un encargo sin resultado. Mientras exista, `siguiente` no
#  da otro encargo. Así el orden secuencial lo garantiza este script, no quien lo ejecuta,
#  aunque los subagentes se lancen en segundo plano. Contiene "<agente> <segundo de entrega>";
#  encargo.txt: el encargo exacto (el hook de Agent exige que el prompt sea este);
#  lanzado: lo apuntan los hooks al lanzar el agente ("<agent_id> <agente> <segundo>");
#  respuesta: la última línea del agente, la apunta el hook SubagentStop.
#  Un encargo sin respuesta caduca a los CADUCIDAD segundos: cuenta como intento fallido.)
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$DIR/../../.." && pwd)"
WEB_SH="$REPO/tools/nginx/web.sh"
APLANAR="$REPO/tools/json/aplanar.sh"
AGENTES="$REPO/.claude/agents"
VERIFICADORES="$REPO/.claude/verificadores"
PROYECTOS="$REPO/proyectos"
MAX_INTENTOS=3
CADUCIDAD=1800   # segundos que puede durar un encargo sin respuesta

# ---------- catálogo de agentes ----------

# Lee las fichas de .claude/agents/*.md y las convierte en JSON.
# Formato de cada ficha: cabecera (name, description, version) y secciones
# "## Produce", "## Necesita" y "## Preguntas".
LEER_FICHAS='
function esc(s) { gsub(/\\/, "\\\\", s); gsub(/"/, "\\\"", s); gsub(/\t/, " ", s); return s }
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
function campo(s) { sub(/^- [^:]*:[ ]*/, "", s); return trim(s) }
function entre_comillas(s) { if (match(s, /`[^`]+`/)) return substr(s, RSTART + 1, RLENGTH - 2); return "" }
function cerrar_opcion() {
  if (!hay_op) return
  ops = ops (nops++ ? "," : "") "{\"label\":\"" esc(op_label) "\",\"descripcion\":\"" esc(op_desc) "\",\"valor\":" (op_valor == "" ? "null" : op_valor) "}"
  hay_op = 0
}
function cerrar_pregunta() {
  cerrar_opcion()
  if (!hay_pr) return
  prs = prs (nprs++ ? "," : "") "{\"id\":\"" esc(pr_id) "\",\"etiqueta\":\"" esc(pr_et) "\",\"pregunta\":\"" esc(pr_pr) "\",\"tipo\":\"" esc(pr_tipo) "\",\"opciones\":[" ops "]}"
  hay_pr = 0
}
function cerrar_agente() {
  cerrar_pregunta()
  if (nombre != "")
    printf "%s{\"name\":\"%s\",\"version\":%s,\"description\":\"%s\",\"produce\":[%s],\"necesita\":[%s],\"preguntas\":[%s]}\n", (nag++ ? "," : ""), esc(nombre), (version ~ /^[1-9][0-9]*$/ ? version : "null"), esc(desc), prod, nec, prs
  nombre = desc = prod = nec = prs = sec = version = ""
  nprod = nnec = nprs = 0
}
FNR == 1 { cerrar_agente(); cab = ($0 == "---"); next }
cab && $0 == "---" { cab = 0; next }
cab && /^name:/ { nombre = trim(substr($0, 6)); next }
cab && /^description:/ { desc = trim(substr($0, 13)); next }
cab && /^version:/ { version = trim(substr($0, 9)); next }
cab { next }
/^## / { cerrar_pregunta(); sec = trim(substr($0, 4)); next }
sec == "Produce" && /^- / { v = entre_comillas($0); if (v != "") prod = prod (nprod++ ? "," : "") "\"" esc(v) "\""; next }
sec == "Necesita" && /otro agente/ { v = entre_comillas($0); if (v != "") nec = nec (nnec++ ? "," : "") "\"" esc(v) "\""; next }
sec == "Preguntas" && /^### / { cerrar_pregunta(); hay_pr = 1; pr_id = trim(substr($0, 5)); pr_et = pr_pr = pr_tipo = ops = ""; nops = 0; next }
sec == "Preguntas" && hay_pr && /^- Etiqueta:/ { pr_et = campo($0); next }
sec == "Preguntas" && hay_pr && /^- Pregunta:/ { pr_pr = campo($0); next }
sec == "Preguntas" && hay_pr && /^- Tipo:/ { pr_tipo = campo($0); next }
sec == "Preguntas" && hay_pr && /^ +[0-9]+\. \*\*/ {
  cerrar_opcion(); hay_op = 1
  l = $0; sub(/^ +[0-9]+\. \*\*/, "", l)
  op_label = l; sub(/\*\*.*$/, "", op_label)
  op_desc = ""; i = index(l, "** — "); if (i > 0) op_desc = trim(substr(l, i + length("** — ")))
  op_valor = ""
  next
}
sec == "Preguntas" && hay_op && /^ +Valor:/ { op_valor = trim(substr($0, index($0, "Valor:") + 6)); next }
END { cerrar_agente() }
'

# El catálogo son los agentes, cada uno con su versión.
catalogo() {
  printf '{\n"agentes": [\n'
  awk "$LEER_FICHAS" "$AGENTES"/*.md
  printf ']\n}\n'
}

# Líneas "<agente><TAB>version|produce|necesita|pregunta<TAB><valor>" de todas las fichas.
fichas() {
  catalogo | "$APLANAR" | awk -F'\t' '
    { split($1, r, "/") }
    r[1] == "agentes" && r[3] == "name" { nombre[r[2]] = $2 }
    r[1] == "agentes" && (r[3] == "version" || r[3] == "produce" || r[3] == "necesita") { lin[++n] = r[2] "\t" r[3] "\t" $2 }
    r[1] == "agentes" && r[3] == "preguntas" && r[5] == "id" { lin[++n] = r[2] "\tpregunta\t" $2 }
    END { for (i = 1; i <= n; i++) { split(lin[i], c, "\t"); print nombre[c[1]] "\t" c[2] "\t" c[3] } }'
}

# ---------- contratos ----------

# version_vigente <carpeta>: número de la versión vigente (la más alta); vacío si no hay contrato.
version_vigente() {
  local f v max=""
  for f in "$1"/contrato.v*.json; do
    [ -f "$f" ] || continue
    v="${f##*/contrato.v}"; v="${v%.json}"
    [[ "$v" =~ ^[1-9][0-9]*$ ]] || continue
    if [ -z "$max" ] || [ "$v" -gt "$max" ]; then max="$v"; fi
  done
  echo "$max"
}

# contrato_vigente <carpeta>: ruta del contrato vigente; vacío si no hay contrato.
contrato_vigente() {
  local v
  v="$(version_vigente "$1")"
  if [ -n "$v" ]; then echo "$1/contrato.v$v.json"; fi
}

# dato <json> <ruta>: un valor del JSON.
dato() { "$APLANAR" "$1" | awk -F'\t' -v r="$2" '$1 == r && !visto { print $2; visto = 1 }'; }

# respuestas <contrato>: las líneas de valores de las respuestas, ordenadas (para comparar versiones).
respuestas() { "$APLANAR" "$1" | awk -F'\t' '$1 ~ /^respuestas\/[^\/]+\/valor(\/|$)/' | LC_ALL=C sort; }

# fijos <contrato>: lo que no cambia entre versiones (proyecto, nombre, temática y equipo).
fijos() { "$APLANAR" "$1" | awk -F'\t' '$1 == "proyecto" || $1 == "nombre" || $1 == "tematica" || $1 ~ /^equipo\//'; }

# Proyectos existentes con su contrato vigente (para "Cambiar un proyecto" en la web).
proyectos_json() {
  local p n c primero=1
  printf '{\n"proyectos": ['
  for p in "$PROYECTOS"/*/; do
    [ -d "$p" ] || continue
    n="$(basename "$p")"
    [[ "$n" =~ ^[a-z0-9-]+$ ]] || continue
    c="$(contrato_vigente "$PROYECTOS/$n")"
    [ $primero -eq 1 ] || printf ','
    primero=0
    printf '\n{"proyecto": "%s", "contrato": ' "$n"
    if [ -n "$c" ]; then cat "$c"; else printf 'null'; fi
    printf '}'
  done
  printf '\n]\n}\n'
}

# ---------- requisitos ----------

abrir() {
  local sirviendo sin_version
  # Si el sitio está enseñando el resultado de un proyecto terminado, se apaga.
  # Si está en marcha otra web de requisitos, no se puede crear otro proyecto a la vez.
  sirviendo="$("$WEB_SH" estado | sed -n 's/^Sirviendo: //p')"
  case "$sirviendo" in
    "$PROYECTOS"/*) "$WEB_SH" parar > /dev/null ;;
    "") ;;
    *) echo "Ya hay otro proyecto en marcha (la web sirve $sirviendo). Termínalo o apágalo con: .claude/skills/proyecto/proyecto.sh cerrar" >&2; exit 1 ;;
  esac
  sin_version="$(fichas | awk -F'\t' '$2 == "version" && $3 !~ /^[1-9][0-9]*$/ { print $1 }')"
  if [ -n "$sin_version" ]; then
    echo "Estos agentes no tienen versión (falta \"version: N\" en su cabecera): $(echo $sin_version)" >&2
    exit 1
  fi
  catalogo > "$DIR/web/catalogo.json"
  proyectos_json > "$DIR/web/proyectos.json"
  "$WEB_SH" arrancar "$DIR/web"
}

rechazar() { echo "$1 He apagado la web." >&2; exit 1; }

esperar() {
  local recibido nombre version carpeta vigente anterior cambiadas orden_eq desde a preguntas
  if ! recibido="$("$WEB_SH" esperar contrato 60)"; then
    "$WEB_SH" parar > /dev/null
    echo "No se aprobó ningún contrato. He apagado la web." >&2
    exit 1
  fi
  "$WEB_SH" parar > /dev/null
  nombre="$(dato "$recibido" proyecto)"
  version="$(dato "$recibido" version)"
  [[ "$nombre" =~ ^[a-z0-9-]+$ ]] || rechazar "El contrato recibido no tiene un nombre de proyecto válido."
  [[ "$version" =~ ^[1-9][0-9]*$ ]] || rechazar "El contrato recibido no tiene una versión válida."
  carpeta="$PROYECTOS/$nombre"
  vigente="$(version_vigente "$carpeta")"
  if [ -f "$carpeta/.trabajo/encargado" ]; then
    rechazar "El agente $(encargado "$carpeta") de $nombre aún está trabajando: espera a su resultado antes de cambiar el proyecto."
  fi

  # Proyecto nuevo: versión 1.
  if [ "$version" -eq 1 ]; then
    [ -z "$vigente" ] || rechazar "Ya existe proyectos/$nombre/ (contrato v$vigente). Para cambiarlo, elige «Cambiar un proyecto» en la web."
    mkdir -p "$carpeta"
    rm -rf "$carpeta/.trabajo"
    mv "$recibido" "$carpeta/contrato.v1.json"
    traza "$carpeta" "-" "-" "CONTRATO" "v1 aprobado"
    echo "Contrato guardado en proyectos/$nombre/contrato.v1.json"
    return 0
  fi

  # Cambio: la versión siguiente a la vigente, con las mismas bases y alguna respuesta distinta.
  [ -n "$vigente" ] || rechazar "No existe ningún contrato en proyectos/$nombre/: no hay nada que cambiar."
  [ "$version" -eq $((vigente + 1)) ] || rechazar "El contrato vigente de $nombre es v$vigente: el cambio tendría que ser v$((vigente + 1)), no v$version."
  anterior="$carpeta/contrato.v$vigente.json"
  [ "$(fijos "$anterior")" = "$(fijos "$recibido")" ] || rechazar "En un cambio solo pueden cambiar las respuestas del test (no el nombre, la temática ni el equipo)."
  cambiadas="$(LC_ALL=C comm -3 <(respuestas "$anterior") <(respuestas "$recibido") | sed 's/^\t//' | cut -d/ -f2 | sort -u)"
  [ -n "$cambiadas" ] || rechazar "No ha cambiado ninguna respuesta: no se crea una versión nueva."
  mv "$recibido" "$carpeta/contrato.v$version.json"

  # Se rehace desde el primer agente, en orden, que hace alguna de las preguntas cambiadas
  # (si ninguno la hace, desde el primero), y todo lo que va detrás.
  orden_eq="$(orden "$carpeta")"
  desde=""
  for a in $orden_eq; do
    preguntas="$(fichas | awk -F'\t' -v a="$a" '$1 == a && $2 == "pregunta" { print $3 }')"
    if [ -n "$preguntas" ] && grep -qxF -f <(printf '%s\n' "$cambiadas") <<< "$preguntas"; then
      desde="$a"
      break
    fi
  done
  [ -n "$desde" ] || desde="$(head -n 1 <<< "$orden_eq")"
  pendientes "$carpeta" "$desde" incluido
  # Lo que queda pendiente empieza sus intentos de cero.
  for a in $orden_eq; do
    if [ ! -f "$carpeta/.trabajo/hecho-$a" ]; then
      rm -f "$carpeta/.trabajo/intentos-$a" "$carpeta/.trabajo/errores-$a.txt"
    fi
  done
  traza "$carpeta" "-" "-" "CONTRATO" "v$version aprobado; cambia: $(echo $cambiadas); se rehace desde $desde"
  echo "Contrato guardado en proyectos/$nombre/contrato.v$version.json"
  echo "Cambia: $(echo $cambiadas). Se rehace desde el agente $desde."
}

cerrar() {
  "$WEB_SH" parar
}

# ---------- construcción ----------

carpeta_de() {  # comprueba el nombre y devuelve la carpeta del proyecto
  [[ "${1:-}" =~ ^[a-z0-9-]+$ ]] || { echo "Nombre de proyecto no válido: ${1:-}" >&2; exit 1; }
  [ -n "$(version_vigente "$PROYECTOS/$1")" ] || { echo "No existe ningún contrato en proyectos/$1/" >&2; exit 1; }
  echo "$PROYECTOS/$1"
}

equipo() { "$APLANAR" "$(contrato_vigente "$1")" | awk -F'\t' '$1 ~ /^equipo\// { print $2 }'; }

# Agentes del equipo en orden: quien produce algo va antes que quien lo necesita.
orden() {
  local eq f a b campo campo2 x y
  eq="$(equipo "$1")"
  f="$(fichas)"
  {
    while read -r a; do [ -n "$a" ] && echo "$a $a"; done <<< "$eq"
    while IFS=$'\t' read -r a campo x; do
      [ "$campo" = necesita ] && grep -qxF "$a" <<< "$eq" || continue
      while IFS=$'\t' read -r b campo2 y; do
        if [ "$campo2" = produce ] && [ "$y" = "$x" ] && [ "$b" != "$a" ] && grep -qxF "$b" <<< "$eq"; then
          echo "$b $a"
        fi
      done <<< "$f"
    done <<< "$f"
  } | tsort
}

produce() { fichas | awk -F'\t' -v a="$1" '$1 == a && $2 == "produce" { print $3; exit }'; }

# Archivos de otros agentes que necesita este agente.
entradas() { fichas | awk -F'\t' -v a="$1" '$1 == a && $2 == "necesita" { print $3 }'; }

intentos() { cat "$1/.trabajo/intentos-$2" 2>/dev/null || echo 0; }

verificar() {  # verificar <carpeta> <agente>: salida del verificador; código 0 si pasa
  if [ -x "$VERIFICADORES/$2.sh" ]; then
    "$VERIFICADORES/$2.sh" "$1"
  else
    echo "OK (el agente $2 no tiene verificador)"
  fi
}

# Hecho = está marcado como terminado (.trabajo/hecho-<agente>), su archivo existe y pasa
# el verificador.
hecho() {
  local carpeta="$1" agente="$2"
  [ -f "$carpeta/.trabajo/hecho-$agente" ] && [ -f "$carpeta/$(produce "$agente")" ] || return 1
  verificar "$carpeta" "$agente" > /dev/null
}

# pendientes <carpeta> <agente> [incluido]: regla secuencial. Deja pendientes a todos los
# agentes que van detrás de <agente> en el orden (y a él también si se pasa "incluido").
pendientes() {
  local a visto=0
  for a in $(orden "$1"); do
    if [ "$a" = "$2" ]; then
      visto=1
      if [ "${3:-}" = incluido ]; then rm -f "$1/.trabajo/hecho-$a"; fi
      continue
    fi
    if [ "$visto" -eq 1 ]; then rm -f "$1/.trabajo/hecho-$a"; fi
  done
}

traza() {  # traza <carpeta> <agente> <intento> <resultado> <detalle>
  local f="$1/traza.csv" detalle="${5//\"/\"\"}"
  [ -s "$f" ] || echo "fecha,hora,agente,intento,resultado,detalle" > "$f"
  echo "$(date '+%F,%T'),$2,$3,$4,\"$detalle\"" >> "$f"
}

encargo() {  # encargo <nombre> <agente>
  local nombre="$1" agente="$2" carpeta="$PROYECTOS/$1" n e
  n=$(( $(intentos "$carpeta" "$agente") + 1 ))
  echo "Proyecto: $nombre"
  echo "Contrato: proyectos/$nombre/contrato.v$(version_vigente "$carpeta").json"
  echo "Tu tarea: escribe proyectos/$nombre/$(produce "$agente") siguiendo tus instrucciones y el contrato."
  while read -r e; do
    [ -n "$e" ] && echo "Lee también, sin modificarlo: proyectos/$nombre/$e"
  done < <(entradas "$agente")
  if [ "$n" -gt 1 ]; then
    echo
    echo "Intento $n de $MAX_INTENTOS. En el intento anterior el verificador encontró estos errores; corrígelos:"
    cat "$carpeta/.trabajo/errores-$agente.txt" 2>/dev/null
  fi
  echo
  echo "Responde al final con una sola línea: TERMINADO, o BLOQUEADO: <qué falta>."
}

# encargado <carpeta>: el agente con el encargo pendiente; vacío si no hay.
encargado() { cut -d' ' -f1 "$1/.trabajo/encargado" 2>/dev/null || true; }

# quitar_encargo <carpeta>: borra el candado y todo lo que va con él.
quitar_encargo() { rm -f "$1/.trabajo/encargado" "$1/.trabajo/encargo.txt" "$1/.trabajo/lanzado" "$1/.trabajo/respuesta"; }

siguiente() {
  local nombre="$1" carpeta a
  carpeta="$(carpeta_de "$nombre")"
  mkdir -p "$carpeta/.trabajo"
  if [ -f "$carpeta/.trabajo/encargado" ]; then
    a="$(encargado "$carpeta")"
    desde="$(cut -d' ' -f2 "$carpeta/.trabajo/encargado")"
    if [ -f "$carpeta/.trabajo/respuesta" ]; then
      echo "ESPERANDO $a"
      echo "El agente $a ya ha respondido. Apúntalo con: .claude/skills/proyecto/proyecto.sh resultado $nombre $a"
      return 0
    fi
    if [[ "$desde" =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - desde )) -lt "$CADUCIDAD" ]; then
      echo "ESPERANDO $a"
      echo "El agente $a tiene un encargo sin resultado. No lances ningún otro agente: espera a su respuesta y apúntala con resultado."
      return 0
    fi
    # Caducado: cuenta como intento fallido y se vuelve a encargar (o se agota).
    n=$(( $(intentos "$carpeta" "$a") + 1 ))
    echo "$n" > "$carpeta/.trabajo/intentos-$a"
    echo "El agente no respondió en $(( CADUCIDAD / 60 )) minutos." > "$carpeta/.trabajo/errores-$a.txt"
    rm -f "$carpeta/.trabajo/hecho-$a"
    quitar_encargo "$carpeta"
    traza "$carpeta" "$a" "$n" "CADUCADO" "Sin respuesta en $(( CADUCIDAD / 60 )) minutos"
  fi
  for a in $(orden "$carpeta"); do
    hecho "$carpeta" "$a" && continue
    if [ "$(intentos "$carpeta" "$a")" -ge "$MAX_INTENTOS" ]; then
      echo "AGOTADO $a"
      echo "El agente $a ha gastado sus $MAX_INTENTOS intentos sin pasar el verificador. Últimos errores:"
      cat "$carpeta/.trabajo/errores-$a.txt" 2>/dev/null
      return 0
    fi
    quitar_encargo "$carpeta"
    encargo "$nombre" "$a" > "$carpeta/.trabajo/encargo.txt"
    echo "$a $(date +%s)" > "$carpeta/.trabajo/encargado"
    traza "$carpeta" "$a" "$(( $(intentos "$carpeta" "$a") + 1 ))" "ENCARGO" "Encargo entregado"
    echo "AGENTE $a"
    cat "$carpeta/.trabajo/encargo.txt"
    return 0
  done
  traza "$carpeta" "-" "-" "LISTO" "Todos los agentes han terminado y pasan su verificador"
  "$WEB_SH" parar > /dev/null
  echo "LISTO"
  "$WEB_SH" arrancar "$carpeta" | sed -n 's/^Web encendida: /Resultado: /p'
  echo "Rastro: proyectos/$nombre/traza.csv"
}

resultado() {
  local nombre="$1" agente="$2" respuesta carpeta n salida
  carpeta="$(carpeta_de "$nombre")"
  mkdir -p "$carpeta/.trabajo"
  if [ ! -f "$carpeta/.trabajo/encargado" ]; then
    echo "No hay ningún encargo pendiente en $nombre: este resultado de $agente no se apunta." >&2
    exit 1
  fi
  if [ "$(encargado "$carpeta")" != "$agente" ]; then
    echo "El encargo pendiente es de $(encargado "$carpeta"), no de $agente: este resultado no se apunta." >&2
    exit 1
  fi
  if [ ! -f "$carpeta/.trabajo/respuesta" ]; then
    echo "El agente $agente aún no ha respondido (no hay .trabajo/respuesta): espera a que termine." >&2
    exit 1
  fi
  respuesta="$(head -n 1 "$carpeta/.trabajo/respuesta")"
  quitar_encargo "$carpeta"
  n=$(( $(intentos "$carpeta" "$agente") + 1 ))
  echo "$n" > "$carpeta/.trabajo/intentos-$agente"
  case "$respuesta" in
    BLOQUEADO*)
      rm -f "$carpeta/.trabajo/hecho-$agente"
      traza "$carpeta" "$agente" "$n" "BLOQUEADO" "$respuesta"
      echo "BLOQUEADO $agente"
      echo "$respuesta"
      return 0
      ;;
  esac
  if salida="$(verificar "$carpeta" "$agente")"; then
    version_vigente "$carpeta" > "$carpeta/.trabajo/hecho-$agente"
    pendientes "$carpeta" "$agente"   # secuencial: lo que va detrás se rehace
    traza "$carpeta" "$agente" "$n" "OK" "$respuesta; $salida"
    echo "OK $agente (intento $n)"
  else
    rm -f "$carpeta/.trabajo/hecho-$agente"
    printf '%s\n' "$salida" > "$carpeta/.trabajo/errores-$agente.txt"
    traza "$carpeta" "$agente" "$n" "ERRORES" "$respuesta; $(printf '%s' "$salida" | tr '\n' ' ')"
    echo "ERRORES $agente (intento $n de $MAX_INTENTOS)"
    printf '%s\n' "$salida"
  fi
}

liberar() {
  local carpeta
  carpeta="$(carpeta_de "$1")"
  if [ ! -f "$carpeta/.trabajo/encargado" ]; then
    echo "No hay ningún encargo pendiente en $1."
    return 0
  fi
  traza "$carpeta" "$(encargado "$carpeta")" "-" "LIBERADO" "Encargo quitado a mano por el usuario"
  quitar_encargo "$carpeta"
  echo "Encargo quitado. Sigue con: .claude/skills/proyecto/proyecto.sh siguiente $1"
}

case "${1:-}" in
  abrir)     abrir ;;
  esperar)   esperar ;;
  cerrar)    cerrar ;;
  siguiente) siguiente "${2:-}" ;;
  resultado) resultado "${2:-}" "${3:-}" ;;
  liberar)   liberar "${2:-}" ;;
  *) echo "Uso: .claude/skills/proyecto/proyecto.sh abrir | esperar | siguiente <nombre> | resultado <nombre> <agente> | cerrar | liberar <nombre>" >&2; exit 1 ;;
esac
