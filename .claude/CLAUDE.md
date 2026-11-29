# Valxyria — sistema de agentes (experimento)

Sistema de agentes en el que el humano tiene el control: el humano elige los
agentes y fija los requisitos. El orquestador no decide nada por su cuenta: las
decisiones están en scripts.

## Funcionamiento

- **Secuencial.** Los agentes nunca trabajan en paralelo: van siempre uno detrás
  de otro, en el orden que fija `proyecto.sh` (quien produce algo va antes que
  quien lo necesita). Cuando un agente se rehace, se rehacen también todos los
  que van detrás de él.
- **Versiones de los agentes.** Cada agente lleva `version: N` en su cabecera
  (1, 2, 3…). Si cambias un agente, sube su versión. El catálogo de la web lista
  los agentes con su versión, y cada contrato apunta las versiones de su equipo.
- **Versiones del contrato.** Cada contrato es `proyectos/<nombre>/contrato.v<N>.json`
  y no se cambia nunca. Un proyecto nuevo empieza en v1. Para cambiarlo, en la web
  se elige «Cambiar un proyecto»: el test sale con las respuestas de la versión
  vigente ya marcadas, solo cambia lo que se toque, y al aprobar se crea la versión
  siguiente. El borrador de la web no se guarda. El trabajo se rehace desde el
  primer agente (en orden) cuyas respuestas han cambiado; lo de antes queda igual.

## Estructura

- `.claude/agents/` — un archivo por agente: versión, instrucciones, límites
  (`maxTurns`), un hook que solo le deja escribir su archivo, y sus secciones
  **Produce**, **Necesita** y **Preguntas** de requisitos.
- `.claude/verificadores/<agente>.sh` — comprueba lo que produce cada agente
  contra el contrato. Sale con 0 si está bien; si no, lista los errores.
- `.claude/skills/proyecto/` — `/proyecto`: web de requisitos (proyecto nuevo o
  cambio de uno existente; nombre, temática, agentes, test) → contrato → construcción
  por los agentes, uno detrás de otro → resultado en la web.
  `proyecto.sh` hace todo el trabajo y toma todas las decisiones.
- `.claude/hooks/registrar-tokens.sh` — hook `Stop`: al terminar cada respuesta,
  apunta en `registro/tokens.csv` los tokens de esa petición, llamada a llamada,
  y mantiene encendido el panel de tokens (`log-tokens.vxya`).
- `.claude/hooks/solo-escribe.sh` — hook de los agentes: bloquea escribir otro archivo, y escribir fuera de su turno (si el encargo pendiente no es suyo o no es el agente concreto lanzado para él).
- `.claude/hooks/orquestador.py` — hooks `PreToolUse`, `SubagentStart` y `SubagentStop` de
  `settings.json`. Capan al orquestador y a cualquier subagente que no sea de proyecto:
  - Write/Edit solo en la carpeta temporal y en la memoria.
  - Bash solo una orden de lectura o de los scripts del sistema, sin operadores.
  - Un agente de proyecto solo se lanza si tiene el encargo, con el encargo exacto como
    prompt y una sola vez.
  - No se puede continuar agentes (SendMessage).
  - La respuesta del agente la guarda el hook en `.trabajo/respuesta`: `resultado` ya no
    la recibe del orquestador.
- **Modo mantenimiento**: para cambiar el sistema, el usuario arranca Claude Code con
  `VALXYRIA_MANTENIMIENTO=1 claude`. Sin eso, nadie puede tocar `.claude/`, `proyectos/`,
  `tools/` ni `registro/`.
- `proyecto.sh liberar <nombre>` quita un encargo colgado. Solo lo ejecuta el usuario en su
  terminal. Los encargos sin respuesta caducan solos a los 30 minutos (cuentan como intento).
- `proyectos/<nombre>/` — contratos (`contrato.v1.json`, `contrato.v2.json`…),
  archivos producidos y `traza.csv` de cada proyecto.
- `tools/` — herramientas aisladas del sistema:
  - `tools/nginx/web.sh` sirve carpetas del repositorio en la IP de Tailscale,
    con nginx encerrado. Sitios, puertos y direcciones en `tools/nginx/sitios.conf`:
    - `proyecto` → `http://proyecto.vxya/` (web de requisitos y resultados, puerto 8787)
    - `panel` → `http://log-tokens.vxya/` (panel de tokens, puerto 8788)
  - `tools/nginx/portada.sh` — portada en el puerto 80: un nginx encerrado que
    mira el nombre escrito en el navegador y reenvía al puerto de ese sitio. Así
    los enlaces no llevan puerto. Explicación de las webs, la portada y HTTPS en
    `tools/nginx/LEEME.md`.
  - `tools/dns/dns.sh` — DNS privado `.vxya`: un dnsmasq encerrado
    que pone nombres a las IPs, solo por Tailscale. No depende de nginx. Los nombres
    están en `tools/dns/nombres.conf` y la explicación en `tools/dns/LEEME.md`.
  - `tools/json/aplanar.sh` convierte JSON en líneas `ruta<TAB>valor`.
  - `tools/panel/` — panel web de tokens.

## Webs

- Usa siempre `tools/nginx/web.sh [--sitio <nombre>]` desde la raíz del
  repositorio: `arrancar [carpeta]`, `parar`, `estado`, `comprobar`, `esperar`.
  Está permitido sin preguntar.
- La portada se maneja con `tools/nginx/portada.sh`: `arrancar`, `parar`,
  `estado`, `comprobar`. `preparar` pide sudo: lo ejecuta el usuario en su
  terminal, nunca tú. No ejecutes nginx de ninguna otra forma.
- Cada sitio sirve una sola carpeta a la vez.
- Los enlaces salen con nombre y sin puerto, y con la IP de reserva, por ejemplo
  `http://log-tokens.vxya/ (o http://100.88.215.91:8788/)`. El nombre solo
  funciona si están encendidos el DNS y la portada.

## DNS

- Usa siempre `tools/dns/dns.sh` desde la raíz del repositorio: `arrancar`,
  `parar`, `estado`, `comprobar`. No ejecutes dnsmasq de otra forma.
- `preparar` pide sudo: lo ejecuta el usuario en su terminal, nunca tú.
- Para añadir o cambiar un nombre, edita `tools/dns/nombres.conf` y después
  ejecuta `parar` y `arrancar`.

## Reglas

- No lances ninguna skill por tu cuenta. Las skills solo se ejecutan cuando el
  usuario las lanza escribiendo `/nombre`.
- Si el usuario quiere empezar un proyecto sin usar `/proyecto`, recuérdale que
  lo escriba. No hagas tú el test ni el contrato.
- Nunca elijas agentes ni inventes requisitos por tu cuenta.
- `.claude/`, `proyectos/`, `tools/` y `registro/` son experimentales y están en
  `.git/info/exclude`. No hagas commit de ellos.
