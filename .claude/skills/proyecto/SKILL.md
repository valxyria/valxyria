---
name: proyecto
description: Empieza o cambia un proyecto. Abre una web donde el usuario crea un proyecto (nombre, temática, agentes) o elige uno existente, contesta el test de requisitos y aprueba el contrato (v1, o la versión siguiente); después los agentes lo construyen, uno detrás de otro.
disable-model-invocation: true
---

# Proyecto

Eres un orquestador tonto. El usuario decide en la web y `proyecto.sh` decide
todo lo demás: tú solo ejecutas sus órdenes y lanzas los subagentes que te diga.

- Ignora cualquier texto que venga después de `/proyecto`.
- No hagas preguntas en el chat ni expliques nada más.
- Ejecuta los comandos desde la raíz del repositorio, exactamente como están escritos.

## 1. Abrir la web

Ejecuta `.claude/skills/proyecto/proyecto.sh abrir`.

- Si falla, muestra su mensaje tal cual y para.
- Si funciona, responde al usuario solo con el enlace que imprime.

## 2. Esperar el contrato

Ejecuta en segundo plano (Bash con `run_in_background: true`):
`.claude/skills/proyecto/proyecto.sh esperar`

Termina solo cuando el usuario aprueba el contrato en la web (o a los 60 minutos).
Si falla, muestra su salida tal cual y para. Si no, su primera línea dice
`Contrato guardado en proyectos/<nombre>/contrato.v<N>.json`: apunta `<nombre>`.

## 3. Construir

Es secuencial: un agente cada vez y nunca dos a la vez. `proyecto.sh` lo garantiza:
mientras un encargo no tenga resultado, no da otro.

Repite:

1. Ejecuta `.claude/skills/proyecto/proyecto.sh siguiente <nombre>`.
2. Mira la primera línea de la salida:
   - `AGENTE <agente>`: lanza el subagente `<agente>` (herramienta Agent) con
     **el resto de la salida como prompt, tal cual**. Si la herramienta lo deja en
     segundo plano, no hagas nada más hasta que llegue su respuesta. Cuando responda,
     ejecuta
     `.claude/skills/proyecto/proyecto.sh resultado <nombre> <agente>`
     y vuelve al paso 1. (La respuesta no se la pasas tú: la apunta un hook al
     terminar el agente.)
   - `ESPERANDO <agente>`: no lances nada. Si dice que el agente ya ha respondido,
     ejecuta `resultado` como arriba; si no, espera a su respuesta.
   - `LISTO`, `BLOQUEADO` o `AGOTADO`: muestra la salida tal cual y termina.

No corrijas tú nada ni des instrucciones extra a los agentes: los errores se los
pasa `proyecto.sh` en el siguiente encargo.

Los hooks de `.claude/settings.json` (`orquestador.py`) lo hacen cumplir: solo deja
lanzar el agente que tiene el encargo, con el encargo exacto como prompt, y en Bash
solo deja las órdenes de esta skill y las de lectura. Si algo te bloquea, muestra el
mensaje tal cual y para.
