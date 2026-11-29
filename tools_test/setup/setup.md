# setup

Paso a paso para instalar Debian 13 en un ordenador nuevo, con el cable de red, de forma que
`setup.sh` funcione a la primera. Al final, cómo ejecutar el script.

## Lo que no se puede cambiar

Si falla alguna de estas cuatro cosas, `setup.sh` se para con un error y hay que reinstalar:

- **Cable de red conectado antes de encender el ordenador.** Si no, Debian no configura el
  puerto del cable y el script dice `Debian did not set up any port for the network cable`.
- **Sin escritorio.** Con escritorio, Debian instala NetworkManager, que se queda con la red, y
  el script da el mismo error aunque el cable funcione.
- **Contraseña de root vacía.** Así el instalador instala `sudo` y se lo da a tu usuario: es la
  única forma de ejecutar el script.
- **Usuario `reyantonalvaro`.** Es el que espera el script (`USER_NAME`). Con otro nombre dice
  `there is no user 'reyantonalvaro' on this computer`.

## 1. Descargar Debian

1. Entra en <https://www.debian.org/download> y pulsa el botón grande de descarga. Baja la
   imagen **netinst** para PC de 64 bits (amd64), de unos 750 MB:
   `debian-13.x.y-amd64-netinst.iso` (hoy, `debian-13.8.0-amd64-netinst.iso`).
2. Si el botón no aparece, está en <https://cdimage.debian.org/debian-cd/current/amd64/iso-cd/>.

No uses la imagen DVD (varios GB) ni las «live»: esta guía es para la netinst.

## 2. Grabar el USB con balenaEtcher

**Se borra todo lo que haya en el USB.** Vale cualquiera de 1 GB o más.

1. Descarga balenaEtcher de <https://etcher.balena.io/> para tu sistema, instálalo y ábrelo.
2. Enchufa el USB.
3. **Flash from file**: elige el archivo `.iso` que has bajado.
4. **Select target**: elige el USB. Fíjate en el nombre y el tamaño: nunca el disco del
   ordenador.
5. **Flash!**: puede pedir la contraseña del administrador. Espera a que acabe de grabar y de
   comprobar (*Validating*) hasta que salga **Flash Complete!**
6. Si Windows dice que hay que formatear el USB, pulsa **Cancelar**: el USB está bien.
7. Quita el USB.

## 3. Instalar Debian

### 3.1. Arrancar desde el USB

1. Conecta el **cable de red** del router al ordenador.
2. Enchufa el USB y enciende el ordenador.
3. Pulsa la tecla del menú de arranque nada más encender. Depende del fabricante: suele ser
   F7, F11, F12 o Esc.
4. Elige el USB (a veces sale como `UEFI: <nombre del USB>`).
5. En el menú de Debian, elige **Graphical install**.

### 3.2. Responder al instalador

Las preguntas salen en este orden. Pulsa **Continuar** después de cada una.

**Idioma y teclado**

1. Idioma: **Spanish - Español**.
2. Ubicación: **España**.
3. Teclado: **Español**.
4. Si pregunta si quieres cargar firmware desde un medio extraíble: **No**.

**Red**

5. Interfaz de red primaria (solo sale si el ordenador tiene varias): **la del cable**, la que
   empieza por `en` (por ejemplo `enp1s0`). Nunca la wifi, la que empieza por `wl`: el wifi lo
   configura `setup.sh`.
6. La red se configura sola. Si sale *La configuración automática de la red ha fallado*,
   **no sigas**: revisa el cable y el router y elige **Reintentar**.
7. Nombre de la máquina: `minipc`.
8. Nombre de dominio: **vacío**.

**Usuarios**

9. Clave del superusuario (root): **vacía**. Al pedirla otra vez: **vacía** también.
10. Nombre completo del nuevo usuario: el que quieras.
11. Nombre de usuario para la cuenta: `reyantonalvaro`.
12. Contraseña del nuevo usuario: **pon una** y repítela. Es la que pedirá `sudo`.

**Reloj**

13. Zona horaria: la de la península (Madrid).

**Disco**

14. Método de particionado: **Guiado - utilizar todo el disco** (el primero, sin LVM).
15. Disco a particionar: **el del ordenador**, no el USB.
16. Esquema de particionado: **Todos los ficheros en una partición**.
17. **Finalizar el particionado y escribir los cambios en el disco**.
18. ¿Desea escribir los cambios en los discos?: **Sí**.

**Gestor de paquetes**

19. ¿Desea analizar medios de instalación adicionales?: **No**.
20. País de la réplica de Debian: **España**.
21. Réplica de Debian: `deb.debian.org`.
22. Información de proxy HTTP: **vacío**.
23. ¿Desea participar en la encuesta sobre el uso de paquetes?: **No**.

**Programas**

24. Selección de programas: deja marcado solo esto:
    - [ ] Entorno de escritorio Debian (**desmárcalo**)
    - [ ] GNOME (**desmárcalo**)
    - [x] servidor SSH (**márcalo**)
    - [x] utilidades estándar del sistema (viene marcado: déjalo)

    Todo lo demás, desmarcado.

**Final**

25. Si pregunta dónde instalar el cargador de arranque GRUB: **Sí**, en **el disco del
    ordenador**, no en el USB.
26. Instalación completada: quita el USB y pulsa **Continuar**. El ordenador se reinicia.

## 4. Ejecutar setup.sh

El cable tiene que seguir conectado.

1. En el ordenador nuevo, entra con `reyantonalvaro` y mira su IP:

   ```
   hostname -I
   ```

2. Desde otro ordenador, en la carpeta de este archivo, copia el script y entra por SSH
   (cambia `<IP>` por la de antes):

   ```
   scp setup.sh reyantonalvaro@<IP>:
   ssh reyantonalvaro@<IP>
   ```

3. Ejecútalo. Pide tu contraseña y luego el nombre y la contraseña del wifi:

   ```
   sudo bash setup.sh
   ```

4. Cuando diga `DONE: the computer is ready`, reinicia:

   ```
   sudo reboot
   ```
