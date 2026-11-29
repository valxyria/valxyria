# Funciones comunes de los verificadores. Se carga con:  source comun.sh <carpeta del proyecto>
#
# Cada verificador recibe la carpeta del proyecto, apunta los fallos con `fallo`
# y termina con `terminar`: sale con 0 si no hay fallos y con 1 si los hay,
# después de listarlos (uno por línea, empezando por "- ").

PROYECTO="$(realpath "${1:?Uso: <verificador> <carpeta del proyecto>}")"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# El contrato vigente es contrato.v<N>.json con la N más alta (la misma regla que proyecto.sh).
CONTRATO="$(ls "$PROYECTO" 2>/dev/null | sed -n 's/^contrato\.v\([1-9][0-9]*\)\.json$/\1/p' | sort -n | tail -n 1)"
CONTRATO="$PROYECTO/contrato.v$CONTRATO.json"
[ -f "$CONTRATO" ] || { echo "- No existe ningún contrato (contrato.v<N>.json) en $PROYECTO"; exit 1; }
PLANO="$("$REPO/tools/json/aplanar.sh" "$CONTRATO")"
FALLOS=()

fallo() { FALLOS+=("$1"); }

# valor <ruta>     → el valor de esa ruta del contrato (vacío si no existe)
valor() { printf '%s\n' "$PLANO" | awk -F'\t' -v r="$1" '$1 == r { print $2; exit }'; }

# valores <ruta>   → los valores de una lista del contrato, uno por línea
valores() { printf '%s\n' "$PLANO" | awk -F'\t' -v p="$1/" 'index($1, p) == 1 { print $2 }'; }

# en_una_linea <archivo>  → el archivo en una sola línea, para buscar etiquetas partidas
en_una_linea() { tr '\n\r\t' '   ' < "$1"; }

# sin_comentarios <abre> <cierra>  → quita los comentarios de la entrada estándar
#   (CSS: sin_comentarios '/*' '*/'   HTML: sin_comentarios '<!--' '-->')
sin_comentarios() {
  awk -v a="$1" -v c="$2" '{
    s = $0; r = ""
    while ((i = index(s, a)) > 0) {
      r = r substr(s, 1, i - 1); s = substr(s, i + length(a))
      j = index(s, c); if (j == 0) { s = ""; break }
      s = substr(s, j + length(c))
    }
    print r s
  }'
}

terminar() {
  if [ "${#FALLOS[@]}" -eq 0 ]; then
    echo "OK"
    exit 0
  fi
  printf -- '- %s\n' "${FALLOS[@]}"
  exit 1
}
