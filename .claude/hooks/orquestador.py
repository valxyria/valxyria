#!/usr/bin/env python3
"""Hooks que capan al orquestador (la sesión principal de Claude) y a cualquier
subagente que no sea un agente de proyecto. Se declaran en .claude/settings.json.

    orquestador.py pre     PreToolUse   (Bash, Write, Edit, NotebookEdit, Agent, Task,
                                         SendMessage, EnterWorktree)
    orquestador.py inicio  SubagentStart
    orquestador.py fin     SubagentStop

Reglas (PreToolUse):
  - Write / Edit / NotebookEdit: solo en la carpeta temporal de la sesión
    (/tmp/claude-<uid>/) y en la carpeta de memoria de este repositorio. Nunca en el
    repositorio ni en la configuración de Claude.
    Los agentes de proyecto (.claude/agents/<agente>.md) quedan fuera de esta regla:
    los vigila su propio hook (solo-escribe.sh).
  - Bash: solo una orden, sin operadores de shell (; & | < > $ ` ( ) { } \\ ni saltos de
    línea), y solo de esta lista:
      .claude/skills/proyecto/proyecto.sh abrir|esperar|siguiente|resultado|cerrar
      tools/nginx/web.sh [--sitio S] estado|comprobar|parar|arrancar [carpeta del repositorio]
      tools/nginx/portada.sh y tools/dns/dns.sh  arrancar|parar|estado|comprobar
      órdenes de lectura: cat ls head tail wc sha256sum md5sum stat diff cmp grep
                          realpath pwd date echo true, y git status|log|diff|show
  - Agent / Task con un agente de proyecto: solo si ese agente tiene el encargo
    pendiente (.trabajo/encargado), aún no se ha lanzado (.trabajo/lanzado) y el
    prompt es exactamente el encargo (.trabajo/encargo.txt). Entonces apunta
    .trabajo/lanzado. Los demás tipos de agente se dejan lanzar: llevan estas mismas
    reglas encima.
  - SendMessage (continuar un agente) y EnterWorktree: bloqueados.

SubagentStart: cuando arranca el agente lanzado, apunta su agent_id en .trabajo/lanzado.
SubagentStop:  cuando ese mismo agente termina, guarda la última línea de su respuesta
               en .trabajo/respuesta. proyecto.sh resultado la lee de ahí: el orquestador
               no puede inventarla.

Modo mantenimiento: si Claude Code se arranca con VALXYRIA_MANTENIMIENTO=1 en el
entorno, estas reglas no se aplican (solo lo puede hacer el usuario, al lanzar claude).
"""
import json
import os
import shlex
import sys
import time

REPO = os.path.realpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
PROYECTOS = os.path.join(REPO, "proyectos")
AGENTES = os.path.join(REPO, ".claude", "agents")
HOME = os.path.realpath(os.path.expanduser("~"))
TEMPORAL = os.path.realpath("/tmp/claude-%d" % os.getuid())
MEMORIA = os.path.join(HOME, ".claude", "projects", REPO.replace("/", "-"), "memory")

LECTURA = {"cat", "ls", "head", "tail", "wc", "sha256sum", "md5sum", "stat", "diff", "cmp",
           "grep", "realpath", "pwd", "date", "echo", "true"}
GIT_LECTURA = {"status", "log", "diff", "show"}
PROYECTO_SH = os.path.join(REPO, ".claude", "skills", "proyecto", "proyecto.sh")
PROYECTO_ORDENES = {"abrir", "esperar", "siguiente", "resultado", "cerrar"}
WEB_SH = os.path.join(REPO, "tools", "nginx", "web.sh")
WEB_ORDENES = {"estado", "comprobar", "parar", "arrancar"}
OTROS_SH = {os.path.join(REPO, "tools", "nginx", "portada.sh"), os.path.join(REPO, "tools", "dns", "dns.sh")}
OTROS_ORDENES = {"arrancar", "parar", "estado", "comprobar"}
PROHIBIDOS = set(";&|<>`$(){}\\\n\r")


def bloquear(motivo):
    print("Bloqueado (orquestador): " + motivo, file=sys.stderr)
    sys.exit(2)


def dentro(ruta, base):
    return ruta == base or ruta.startswith(base + os.sep)


def agentes_proyecto():
    try:
        return {f[:-3] for f in os.listdir(AGENTES) if f.endswith(".md")}
    except OSError:
        return set()


def leer(ruta):
    try:
        with open(ruta, encoding="utf-8") as f:
            return f.read()
    except OSError:
        return None


def escribir(ruta, texto):
    with open(ruta, "w", encoding="utf-8") as f:
        f.write(texto)


def trabajos():
    """Carpetas .trabajo de todos los proyectos."""
    try:
        nombres = sorted(os.listdir(PROYECTOS))
    except OSError:
        return []
    return [os.path.join(PROYECTOS, n, ".trabajo") for n in nombres
            if os.path.isdir(os.path.join(PROYECTOS, n, ".trabajo"))]


def encargado(trabajo):
    t = leer(os.path.join(trabajo, "encargado"))
    return t.split()[0] if t and t.split() else ""


def normalizar(texto):
    lineas = [l.rstrip() for l in (texto or "").replace("\r", "").split("\n")]
    while lineas and not lineas[0]:
        lineas.pop(0)
    while lineas and not lineas[-1]:
        lineas.pop()
    return "\n".join(lineas)


def ruta_absoluta(ruta, cwd):
    if not os.path.isabs(ruta):
        ruta = os.path.join(cwd or REPO, ruta)
    return os.path.realpath(ruta)


# ---------- PreToolUse ----------

def escritura(entrada, cwd):
    ti = entrada.get("tool_input") or {}
    ruta = ti.get("file_path") or ti.get("notebook_path")
    if not ruta:
        bloquear("no sé qué archivo quieres escribir.")
    ruta = ruta_absoluta(ruta, cwd)
    if dentro(ruta, TEMPORAL) or dentro(ruta, MEMORIA):
        return
    bloquear("el orquestador solo puede escribir en la carpeta temporal de la sesión o en "
             "su memoria, no %s. Los archivos de los proyectos los escriben sus agentes." % ruta)


def bash(entrada, cwd):
    orden = (entrada.get("tool_input") or {}).get("command") or ""
    malos = sorted(set(orden) & PROHIBIDOS)
    if malos:
        bloquear("en Bash no se permiten operadores de shell (%s). Una sola orden de la lista "
                 "permitida." % " ".join(repr(c) for c in malos))
    try:
        palabras = shlex.split(orden)
    except ValueError as e:
        bloquear("no entiendo la orden (%s)." % e)
    if not palabras:
        bloquear("orden vacía.")
    prog, args = palabras[0], palabras[1:]
    if "/" in prog:
        prog_abs = ruta_absoluta(prog, cwd)
        if prog_abs == PROYECTO_SH:
            if args and args[0] in PROYECTO_ORDENES:
                return
            bloquear("de proyecto.sh solo puedes usar: %s." % ", ".join(sorted(PROYECTO_ORDENES)))
        if prog_abs == WEB_SH:
            resto = args[2:] if args[:1] == ["--sitio"] else args
            if resto and resto[0] in WEB_ORDENES:
                if resto[0] == "arrancar" and len(resto) > 1 and not dentro(ruta_absoluta(resto[1], cwd), REPO):
                    bloquear("web.sh solo puede servir carpetas del repositorio.")
                return
            bloquear("de web.sh solo puedes usar: %s." % ", ".join(sorted(WEB_ORDENES)))
        if prog_abs in OTROS_SH:
            if args and args[0] in OTROS_ORDENES:
                return
            bloquear("de %s solo puedes usar: %s." % (os.path.basename(prog_abs), ", ".join(sorted(OTROS_ORDENES))))
        bloquear("no puedes ejecutar %s." % prog)
    if prog in LECTURA:
        return
    if prog == "git" and args and args[0] in GIT_LECTURA:
        if any(a.startswith(("--output", "--ext-diff", "--textconv", "-c")) for a in args[1:]):
            bloquear("esa opción de git no está permitida.")
        return
    bloquear("la orden %s no está en la lista permitida (solo lectura y los scripts del sistema)." % prog)


def agente(entrada):
    ti = entrada.get("tool_input") or {}
    tipo = ti.get("subagent_type") or "general-purpose"
    if tipo not in agentes_proyecto():
        return
    if ti.get("isolation"):
        bloquear("los agentes de proyecto no se lanzan aislados.")
    for trabajo in trabajos():
        if encargado(trabajo) != tipo:
            continue
        if os.path.exists(os.path.join(trabajo, "lanzado")):
            bloquear("el agente %s ya está lanzado para este encargo; espera a su respuesta." % tipo)
        esperado = leer(os.path.join(trabajo, "encargo.txt"))
        if esperado is None or normalizar(ti.get("prompt")) != normalizar(esperado):
            bloquear("el prompt no es el encargo exacto que dio proyecto.sh siguiente.")
        escribir(os.path.join(trabajo, "lanzado"), "pendiente %s %d\n" % (tipo, time.time()))
        return
    bloquear("el agente %s no tiene ningún encargo pendiente; los encargos los da proyecto.sh siguiente." % tipo)


def pre(entrada):
    herramienta = entrada.get("tool_name") or ""
    cwd = entrada.get("cwd") or REPO
    if entrada.get("agent_id") and entrada.get("agent_type") in agentes_proyecto():
        return  # agente de proyecto: lo vigila solo-escribe.sh
    if herramienta in ("Write", "Edit", "NotebookEdit"):
        escritura(entrada, cwd)
    elif herramienta == "Bash":
        bash(entrada, cwd)
    elif herramienta in ("Agent", "Task"):
        agente(entrada)
    elif herramienta == "SendMessage":
        bloquear("no se puede continuar un agente: cada encargo lo da proyecto.sh siguiente.")
    elif herramienta == "EnterWorktree":
        bloquear("no se puede cambiar de copia de trabajo.")


# ---------- SubagentStart / SubagentStop ----------

def inicio(entrada):
    tipo, ident = entrada.get("agent_type"), entrada.get("agent_id")
    if not ident or tipo not in agentes_proyecto():
        return
    for trabajo in trabajos():
        lanzado = leer(os.path.join(trabajo, "lanzado")) or ""
        if encargado(trabajo) == tipo and lanzado.startswith("pendiente "):
            escribir(os.path.join(trabajo, "lanzado"), "%s %s %d\n" % (ident, tipo, time.time()))
            return


def ultimo_mensaje(entrada):
    texto = entrada.get("last_assistant_message")
    if texto:
        return texto
    ruta = entrada.get("agent_transcript_path")
    texto = ""
    try:
        with open(ruta, encoding="utf-8") as f:
            for linea in f:
                try:
                    m = json.loads(linea).get("message") or {}
                except ValueError:
                    continue
                if m.get("role") != "assistant":
                    continue
                c = m.get("content")
                partes = [c] if isinstance(c, str) else [p.get("text", "") for p in c or [] if isinstance(p, dict) and p.get("type") == "text"]
                if "".join(partes).strip():
                    texto = "".join(partes)
    except (OSError, TypeError):
        pass
    return texto


def fin(entrada):
    ident = entrada.get("agent_id")
    if not ident:
        return
    for trabajo in trabajos():
        lanzado = (leer(os.path.join(trabajo, "lanzado")) or "").split()
        if lanzado and lanzado[0] == ident:
            lineas = [l.strip() for l in ultimo_mensaje(entrada).splitlines() if l.strip()]
            escribir(os.path.join(trabajo, "respuesta"), (lineas[-1] if lineas else "") + "\n")
            return


def main():
    if os.environ.get("VALXYRIA_MANTENIMIENTO") == "1":
        return
    modo = sys.argv[1] if len(sys.argv) > 1 else ""
    try:
        entrada = json.load(sys.stdin)
    except ValueError:
        if modo == "pre":
            bloquear("no entiendo la entrada del hook.")
        return
    {"pre": pre, "inicio": inicio, "fin": fin}.get(modo, lambda e: None)(entrada)


if __name__ == "__main__":
    main()
