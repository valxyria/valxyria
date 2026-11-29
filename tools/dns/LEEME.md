# DNS privado de valxyria

Pone nombres a las IPs, por ejemplo `log-tokens.vxya` en vez de
`100.88.215.91`. Funciona en todos tus dispositivos con Tailscale, estés en casa
o fuera. No depende de nginx: solo traduce nombres a IPs.

## Cómo funciona

```
móvil ──► DNS de Tailscale (100.100.100.100)
             │  ¿termina en .vxya?
             ├─ sí ─► este DNS (mini PC, puerto 53) ─► 100.88.215.91
             └─ no ─► Internet, como siempre
```

- **Dominio `.vxya`.** Es una terminación inventada, corta y que no existe en
  Internet, así que no tapa ninguna web real. No se usa `.com` porque ese sí es
  de Internet: si alguien comprara el nombre y tu DNS estuviera apagado, el
  navegador te llevaría a su web sin avisar. El único riesgo de `.vxya` es que
  algún día se cree de verdad, y es muy improbable. La alternativa sin ningún
  riesgo sería `.internal`, que está reservada para redes privadas.
- **Solo contesta sus nombres.** Cualquier otra pregunta la rechaza: no hace
  de DNS para Internet.

## Piezas (todo dentro de `tools/dns/`)

| Archivo | Qué es |
|---|---|
| `bin/dnsmasq` | dnsmasq 2.91 de Debian 13, sacado del paquete oficial `dnsmasq-base` sin instalarlo. Usa librerías que el sistema ya tenía. |
| `bin/setpriv` | Copia de `/usr/bin/setpriv` (util-linux). Monta la jaula y lleva el permiso del puerto 53. |
| `nombres.conf` | Tus nombres. **Es lo único que se edita a mano.** |
| `dns.sh` | Arranca, para y comprueba el DNS. |
| `estado/` | Lo único donde dnsmasq puede escribir: configuración generada, PID y registro de consultas. |

## La burbuja

- **No se instala nada ni se toca el sistema.** No hay paquetes, servicios ni
  cambios en `/etc`.
- **Corre como tu usuario**, no como root.
- **Jaula Landlock**, del propio núcleo de Linux: dnsmasq puede leer el disco,
  pero solo puede escribir en `estado/`. `no-new-privs` impide que gane más
  permisos.
- **Solo escucha en la interfaz de Tailscale (`tailscale0`).** No es accesible
  desde la Wi‑Fi de casa ni desde Internet.
- **El puerto 53.** Linux solo deja abrir puertos por debajo de 1024 a root, y
  los DNS usan el 53 (el panel de Tailscale no deja poner otro). Por eso `preparar` da, una sola
  vez y con sudo, el permiso `cap_net_bind_service` al archivo `bin/setpriv`.
  Ese permiso solo sirve para abrir puertos bajos y queda guardado en el propio
  archivo; no se cambia nada del sistema. `setpriv` se lo pasa a dnsmasq al
  encerrarlo.
- **Un detalle de seguridad:** cualquier programa de tu usuario podría usar
  `bin/setpriv` para abrir un puerto bajo. En un mini PC personal es un riesgo
  pequeño. Si alguien modifica el archivo, Linux le quita el permiso
  automáticamente.

## Ponerlo en marcha

1. **Permiso del puerto 53** (una sola vez, en una terminal del mini PC; pide tu contraseña).
   Es el único comando con sudo:
   ```
   sudo /usr/sbin/setcap cap_net_bind_service=ep /home/reyantonalvaro/valxyria/tools/dns/bin/setpriv
   ```
   `tools/dns/dns.sh preparar` ejecuta exactamente ese comando.
   - Comprobarlo (sin sudo):
     `/usr/sbin/getcap tools/dns/bin/setpriv` → `tools/dns/bin/setpriv cap_net_bind_service=ep`
   - Quitar el permiso:
     `sudo /usr/sbin/setcap -r /home/reyantonalvaro/valxyria/tools/dns/bin/setpriv`
2. **Arrancar:**
   ```
   tools/dns/dns.sh arrancar
   ```
3. **Avisar a Tailscale** (una sola vez, en https://login.tailscale.com/admin/dns):
   - *Nameservers* → *Add nameserver* → *Custom*
   - IP: `100.88.215.91`
   - Activa *Restrict to domain* y escribe `vxya`
   - *Save*
4. **Comprobar:**
   ```
   tools/dns/dns.sh comprobar
   ```
   En la tabla, la columna *Tailscale* debe dar la IP de cada nombre.

## Uso diario

- `tools/dns/dns.sh estado` — si está encendido y qué nombres tiene.
- **Añadir un nombre:** añade una línea a `nombres.conf` y después ejecuta
  `tools/dns/dns.sh parar && tools/dns/dns.sh arrancar`.
- **Al reiniciar el mini PC** el DNS queda apagado: vuelve a ejecutar
  `arrancar`. El permiso del paso 1 no se pierde.
- **En el navegador**, escribe la dirección completa con `http://`, por ejemplo
  `http://log-tokens.vxya/`. Si no, algunos navegadores la buscan en Google. Lo
  más cómodo es guardarla en marcadores. No lleva puerto porque
  `tools/nginx/portada.sh` atiende el puerto 80 y reenvía a cada web.

## Quitarlo del todo

```
tools/dns/dns.sh parar
rm -r tools/dns
```
Después borra el nameserver en el panel de Tailscale. Al borrar el archivo,
desaparece también el permiso del puerto 53.
