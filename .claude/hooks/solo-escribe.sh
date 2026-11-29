#!/usr/bin/env bash
# Hook PreToolUse de los agentes (se declara en el frontmatter de cada agente):
# solo deja escribir el archivo que produce ese agente, y solo cuando el encargo
# pendiente del proyecto es suyo (proyectos/<proyecto>/.trabajo/encargado, que apunta
# proyecto.sh) y él es el agente concreto lanzado para ese encargo (su agent_id está en
# proyectos/<proyecto>/.trabajo/lanzado). Así ningún agente trabaja fuera de su turno.
#
#   solo-escribe.sh <archivo> <agente>        p. ej.  solo-escribe.sh index.html html
#
# Permite escribir proyectos/<proyecto>/<archivo> y bloquea todo lo demás
# (código de salida 2: Claude Code cancela la acción y le explica el motivo al agente).
set -uo pipefail

permitido="${1:?Uso: solo-escribe.sh <archivo> <agente>}"
agente="${2:?Uso: solo-escribe.sh <archivo> <agente>}"
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

entrada="$(cat)"
ruta="$(sed -n 's/.*"file_path" *: *"\([^"]*\)".*/\1/p' <<< "$entrada" | head -n 1)"
id="$(sed -n 's/.*"agent_id" *: *"\([^"]*\)".*/\1/p' <<< "$entrada" | head -n 1)"
if [ -z "$ruta" ]; then
  echo "Bloqueado: no sé qué archivo quieres escribir." >&2
  exit 2
fi
case "$ruta" in /*) ;; *) ruta="$REPO/$ruta" ;; esac
ruta="$(realpath -m "$ruta")"

if [[ "$ruta" =~ ^"$REPO"/proyectos/([a-z0-9-]+)/"$permitido"$ ]]; then
  proyecto="${BASH_REMATCH[1]}"
  turno="$(cut -d' ' -f1 "$REPO/proyectos/$proyecto/.trabajo/encargado" 2>/dev/null)"
  if [ "$turno" = "$agente" ]; then
    # Además, tiene que ser el agente concreto que se lanzó para este encargo
    # (orquestador.py apunta su agent_id en .trabajo/lanzado al arrancar).
    lanzado="$(cut -d' ' -f1 "$REPO/proyectos/$proyecto/.trabajo/lanzado" 2>/dev/null)"
    if [ -n "$id" ] && [ "$id" = "$lanzado" ]; then
      exit 0
    fi
    echo "Bloqueado: no es tu encargo. El encargo de $agente en $proyecto lo tiene otro agente lanzado por proyecto.sh, no tú." >&2
    exit 2
  fi
  if [ -z "$turno" ]; then
    echo "Bloqueado: no es tu turno. $proyecto no tiene ningún encargo pendiente; los encargos los da proyecto.sh." >&2
  else
    echo "Bloqueado: no es tu turno. El encargo pendiente de $proyecto es del agente $turno, no de $agente." >&2
  fi
  exit 2
fi
echo "Bloqueado: este agente solo puede escribir proyectos/<proyecto>/$permitido, no $ruta." >&2
exit 2
