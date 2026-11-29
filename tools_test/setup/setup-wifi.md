# setup-wifi

Instalar Debian 13 por **wifi**, sin cable, para ver qué pregunta el instalador. Solo cambia la
parte de la red: el resto es igual que en `setup.md`.

**`setup.sh`, tal como está, no funciona con esta instalación.** El instalador solo configura una
tarjeta de red: si eliges la wifi, el cable queda sin configurar y el script se para en el paso 1
con `Debian did not set up any port for the network cable`.

## 1. Descargar Debian y grabar el USB

Igual que en `setup.md`, apartados 1 y 2: la imagen netinst y balenaEtcher.

## 2. Arrancar desde el USB

1. **No conectes el cable de red.** Si está conectado, el instalador puede coger el cable.
2. Enchufa el USB y enciende el ordenador.
3. Pulsa la tecla del menú de arranque (F7, F11, F12 o Esc, según el fabricante) y elige el USB.
4. En el menú de Debian, elige **Graphical install**.

## 3. Responder al instalador

Las preguntas salen en este orden. Pulsa **Continuar** después de cada una.

**Idioma y teclado**

1. Idioma: **Spanish - Español**.
2. Ubicación: **España**.
3. Teclado: **Español**.
4. Si dice que falta firmware y pregunta si quieres cargarlo desde un medio extraíble: **No**.
   Ver «Errores que pueden salir», abajo.

**Red (lo que cambia respecto al cable)**

5. Interfaz de red primaria (solo sale si el ordenador tiene varias): **la wifi**, la que empieza
   por `wl` (por ejemplo `wlp2s0`). Si no aparece ninguna que empiece por `wl`, el instalador no
   ve la tarjeta wifi: ver «Errores que pueden salir».
6. ESSID inalámbrico (el nombre de la red): elige tu red de la lista. Si no sale (red oculta),
   elige la opción de escribirlo a mano y escríbelo exactamente igual, con mayúsculas.
7. Tipo de red inalámbrica: **WPA/WPA2 PSK** (la normal de casa, con contraseña).
8. Frase de acceso WPA/WPA2: la contraseña del wifi (de 8 a 63 caracteres).
9. Se conecta y pide la IP al router (DHCP). Si sale un error, ver «Errores que pueden salir».
10. Nombre de la máquina: `minipc`.
11. Nombre de dominio: **vacío**.

**Usuarios**

12. Clave del superusuario (root): **vacía**. Al pedirla otra vez: **vacía** también.
13. Nombre completo del nuevo usuario: el que quieras.
14. Nombre de usuario para la cuenta: `reyantonalvaro`.
15. Contraseña del nuevo usuario: **pon una** y repítela. Es la que pedirá `sudo`.

**Reloj**

16. Zona horaria: la de la península (Madrid).

**Disco**

17. Método de particionado: **Guiado - utilizar todo el disco** (el primero, sin LVM).
18. Disco a particionar: **el del ordenador**, no el USB.
19. Esquema de particionado: **Todos los ficheros en una partición**.
20. **Finalizar el particionado y escribir los cambios en el disco**.
21. ¿Desea escribir los cambios en los discos?: **Sí**.

**Gestor de paquetes**

22. ¿Desea analizar medios de instalación adicionales?: **No**.
23. País de la réplica de Debian: **España**.
24. Réplica de Debian: `deb.debian.org`.
25. Información de proxy HTTP: **vacío**.
26. ¿Desea participar en la encuesta sobre el uso de paquetes?: **No**.

**Programas**

27. Selección de programas: deja marcado solo esto:
    - [ ] Entorno de escritorio Debian (**desmárcalo**)
    - [ ] GNOME (**desmárcalo**)
    - [x] servidor SSH (**márcalo**)
    - [x] utilidades estándar del sistema (viene marcado: déjalo)

    Todo lo demás, desmarcado.

**Final**

28. Si pregunta dónde instalar el cargador de arranque GRUB: **Sí**, en **el disco del
    ordenador**, no en el USB.
29. Instalación completada: quita el USB y pulsa **Continuar**. El ordenador se reinicia.

Al arrancar, el wifi se conecta solo. La red queda escrita en `/etc/network/interfaces`, con la
contraseña tal cual (sin cifrar); el archivo solo lo puede leer root.

## Errores que pueden salir

Apunta el texto exacto de cada error que salga: con él se sabe cuál de estos es.

- **Falta firmware** («algunos dispositivos necesitan firmware no libre…» y una lista de
  archivos). La netinst ya trae el firmware de casi todas las tarjetas, pero a veces avisa de
  archivos que no hacen falta para que funcione.
  - Contesta **No** y sigue.
  - Si después la wifi sale en la lista de interfaces (paso 5) y se ven las redes (paso 6), era
    un aviso sin importancia.
  - Si la wifi no sale, ese firmware sí hacía falta: instala con cable, como en `setup.md`.
- **Falla el intercambio de claves con el punto de acceso** (después del paso 8). Casi siempre es
  la contraseña o el nombre de la red: vuelve atrás y escríbelos otra vez. Si están bien y el
  router está solo en WPA3, puede que no conecte: ponlo en WPA2/WPA3 (mixto) mientras instalas.
- **La configuración automática de la red ha fallado** (el router no da IP). Elige
  **Reintentar**. Si vuelve a fallar, acerca el ordenador al router y repite desde el paso 6.
  No elijas «No configurar la red»: sin red, la netinst instala un sistema a medias.
- **Error al descargar de la réplica** (más adelante, en el gestor de paquetes o al instalar
  programas). Se ha cortado el wifi: elige **Reintentar**.
