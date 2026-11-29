#!/usr/bin/env bash
# Verificador del agente css: comprueba proyectos/<proyecto>/styles.css contra el contrato
# y contra el index.html del proyecto.
#   .claude/verificadores/css.sh <carpeta del proyecto>
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/comun.sh" "$@"

CSS="$PROYECTO/styles.css"
HTML="$PROYECTO/index.html"
[ -s "$CSS" ] || { fallo "No existe styles.css o está vacío."; terminar; }
T="$(en_una_linea "$CSS" | sin_comentarios '/*' '*/')"

# Sintaxis mínima
[ "$(printf '%s' "$T" | tr -cd '{' | wc -c)" -eq "$(printf '%s' "$T" | tr -cd '}' | wc -c)" ] \
  || fallo 'Las llaves { } no están equilibradas.'
printf '%s' "$T" | grep -qiE '@import|url\([[:space:]]*["'"'"']?https?:' \
  && fallo 'Usa recursos externos (@import o url(http…)): todo debe ser local.'

# Paleta del contrato
if [ "$(valor respuestas/css.colores/valor)" != "decide_el_agente" ]; then
  for clave in fondo texto acento; do
    color="$(valor "respuestas/css.colores/valor/$clave")"
    [ -n "$color" ] || continue
    printf '%s' "$T" | grep -qiF "$color" || fallo "No se usa el color $clave del contrato ($color)."
  done
fi

# Tipografía del contrato (se comprueba la primera fuente de cada lista)
if [ "$(valor respuestas/css.tipografia/valor)" != "decide_el_agente" ]; then
  for clave in titulos texto; do
    fuente="$(valor "respuestas/css.tipografia/valor/$clave" | cut -d, -f1 | tr -d '"'"'"' ')"
    [ -n "$fuente" ] || continue
    # Vale directamente en font-family, o en una variable (--x: Georgia…) que font-family usa con var()
    if ! printf '%s' "$T" | grep -qiE "font-family:[^;}]*$fuente"; then
      variables="$(printf '%s' "$T" | grep -oiE -- "--[a-z0-9_-]+:[^;}]*$fuente" | cut -d: -f1 | sort -u)"
      usada=0
      while read -r v; do
        [ -n "$v" ] && printf '%s' "$T" | grep -qiE -- "font-family:[^;}]*var\($v[,)]" && usada=1
      done <<< "$variables"
      [ "$usada" -eq 1 ] || fallo "No se usa la tipografía de $clave del contrato ($fuente)."
    fi
  done
fi

# Clases: las del HTML deben tener estilo, y el CSS no puede inventar clases
if [ -s "$HTML" ]; then
  clases_html="$(grep -oE 'class="[^"]*"' "$HTML" | sed 's/^class="//; s/"$//' | tr ' ' '\n' | grep -v '^$' | sort -u)"
  # Selectores: lo que va antes de cada "{" (también dentro de @media)
  clases_css="$(printf '%s' "$T" | awk 'BEGIN { RS = "}" } {
      n = split($0, partes, "{")
      for (i = 1; i < n; i++) {
        s = partes[i]
        sub(/.*;/, "", s)   # lo anterior a un ";" no es selector (p. ej. @import)
        while (match(s, /\.[a-zA-Z_-][a-zA-Z0-9_-]*/)) { print substr(s, RSTART + 1, RLENGTH - 1); s = substr(s, RSTART + RLENGTH) }
      }
    }' | sort -u)"
  while read -r c; do
    [ -n "$c" ] || continue
    printf '%s\n' "$clases_css" | grep -qxF "$c" || fallo "La clase .$c del HTML no tiene ninguna regla."
  done <<< "$clases_html"
  while read -r c; do
    [ -n "$c" ] || continue
    printf '%s\n' "$clases_html" | grep -qxF "$c" || fallo "La clase .$c no existe en el HTML: no inventes clases."
  done <<< "$clases_css"
fi

terminar
