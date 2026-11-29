#!/usr/bin/env bash
# Aplana un JSON en líneas "ruta<TAB>valor", sin jq ni Python.
#
#   tools/json/aplanar.sh archivo.json
#
# Ejemplo: {"a": {"b": [1, "x"]}}  →  a/b/0<TAB>1
#                                      a/b/1<TAB>x
# Las cadenas salen sin comillas, con \" \\ y \/ resueltos; el resto de escapes
# (\n, \t, \u…) se quedan tal cual para que cada valor ocupe una sola línea.
set -euo pipefail

exec awk '
BEGIN { RS = "\001" }
{ s = s $0 }
function componente(k) { return tipo[k] == "a" ? indice[k] : clave[k] }
function ruta(   k, r) { r = ""; for (k = 1; k <= d; k++) r = r (k > 1 ? "/" : "") componente(k); return r }
END {
  n = length(s); i = 1; d = 0
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "{" || c == "[") { d++; tipo[d] = (c == "{") ? "o" : "a"; indice[d] = 0; clave[d] = ""; esperando = (c == "{"); i++; continue }
    if (c == "}" || c == "]") { d--; i++; continue }
    if (c == ",") { if (tipo[d] == "a") indice[d]++; else esperando = 1; i++; continue }
    if (c == ":") { esperando = 0; i++; continue }
    if (c == " " || c == "\t" || c == "\r" || c == "\n") { i++; continue }
    if (c == "\"") {
      j = i + 1; v = ""
      while (j <= n) {
        c = substr(s, j, 1)
        if (c == "\\") {
          e = substr(s, j + 1, 1)
          v = v ((e == "\"" || e == "\\" || e == "/") ? e : "\\" e)
          j += 2; continue
        }
        if (c == "\"") break
        v = v c; j++
      }
      i = j + 1
      if (tipo[d] == "o" && esperando) clave[d] = v
      else print ruta() "\t" v
      continue
    }
    j = i
    while (j <= n && index(",}] \t\r\n", substr(s, j, 1)) == 0) j++
    print ruta() "\t" substr(s, i, j - i)
    i = j
  }
}
' "$@"
