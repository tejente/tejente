# Llevar una red a otro Tejente

[In English](MOVE_A_NETWORK.md)

Una red entera (su conocimiento, documentos, trabajos, flujos, formularios, miembros y ajustes) puede salir de una
instancia como un solo archivo y entrar en otra. Sirve para pasar a un servidor propio o para entregar a un
cliente su red.

**No sustituye a la copia de seguridad.** Se lleva una red, no la instancia: las cuentas, las claves y los
secretos se quedan. Sigue haciendo [copias de la instancia](INSTALL.md#backups-by-hand).

## Antes de empezar

- Hace falta administrar la red en el origen y tener la **cuenta de la instancia** en el destino.
- `TEJENTE_JOBS_INTERVAL=0` deja apagadas las dos cosas: en el origen se rechaza la exportación y en el destino
  el archivo sube y se queda esperando sin importarse.
- El destino debe tener la misma versión de Tejente o una más nueva. Un archivo de un formato más nuevo se
  rechaza y lo dice: actualiza el destino.
- Cada versión admite los formatos que escribieron las versiones de los dos últimos años.
- **No importes durante una actualización**, mientras aún esté arrancando un servidor de la versión anterior:
  puede tomar la red que se está importando por una borrada, y eso solo se arregla a mano en la base de datos.
- El archivo debe venir de **alguien de confianza**. Sus flujos y sus habilidades son instrucciones que siguen
  los agentes.

## 1. Sacar la red

1. En el origen, entra como administración de la red y abre **Configuraciones** de la red, **Exportar red**
   (`/n/<red>/settings/export`).
2. Lee qué lleva: todo, también lo que tú no puedes ver, con los correos de los miembros. Se avisa por correo al
   resto de quienes administran.
3. Decide si le pones contraseña (apartado siguiente).
4. Pulsa **Exportar red**. Puedes salir de la página: se prepara sola.
5. Cuando esté lista, pulsa **Descargar**.

Sin contraseña se descarga un `.zip` que abre cualquier programa: quien lo tenga puede leerlo todo. Con
contraseña se descarga un archivo `.tejente` que solo abre Tejente.

Si los archivos se guardan en el disco del servidor, una exportación lista y una subida en curso están entre
ellos: la [copia de cada noche](../tejente/README.md#nightly-backups-in-another-place) las incluye, así que crece
y tiene la aplicación parada más tiempo. Quita la exportación cuando termines con ella.

La exportación se guarda en el servidor **7 días**. Lo que se purgue o se retire después sigue dentro: cuando ya
tengas lo que necesitas, pulsa **Quitarlo**.

### La contraseña

- Es opcional, de 12 a 256 caracteres. Mejor una frase larga propia que un código corto.
- **No hay forma de recuperarla**, tampoco para quien administra el servidor. Sin ella el archivo no sirve:
  exporta de nuevo.
- Envíala por otro camino que el archivo.
- Una exportación hecha sin contraseña sigue sin ella. Para protegerla, haz otra.

### Comprobar lo descargado

De un archivo sin contraseña (`zip` y `unzip` vienen en macOS y en casi todo Linux):

```sh
unzip -tq example.zip
```

Responde `No errors detected in compressed data of example.zip.` Un archivo protegido no es un zip; empieza por
las letras `TJNP`:

```sh
head -c 4 example.tejente
```

Si copias el archivo de una máquina a otra, este número tiene que ser el mismo en las dos:

```sh
shasum -a 256 example.tejente
```

## 2. Traerla a la otra instancia

### Sitio y límites

- El archivo más grande que se admite es `TEJENTE_IMPORT_MAX_MB`, 5120 MB si no lo cambias
  ([ENVIRONMENT.md](ENVIRONMENT.md#jobs-and-limits)).
- Mientras importa, el servidor guarda lo subido, una copia abierta y los archivos de la red nueva. Si los
  archivos se guardan en el disco del servidor, ten libre **tres veces el tamaño del archivo**. La copia abierta
  se hace en la carpeta de trabajo, `/tmp` de la aplicación: en una instalación con Docker Compose está dentro
  del contenedor `app`. Desde la carpeta de `docker-compose.yml` (`/opt/tejente` con el script de instalación):

  ```sh
  sudo docker compose exec app df -h /tmp /data/vault
  ```

  Si Tejente corre sin contenedor, `df -h /tmp`.
- Un proxy inverso delante de Tejente tiene que admitir peticiones de **al menos 8 MiB**, lo que mide cada parte.
  Caddy las admite; nginx admite 1 MiB si no pones `client_max_body_size`
  ([INSTALL.md](INSTALL.md#3-docker-compose-behind-your-own-proxy)).
- Las filas de administración de una red (miembros, roles, sus historiales y el registro de administración) se
  importan hasta 200.000 filas y 128 MiB. La exportación no tiene ese límite: una red que lo pase se exporta y no
  se puede importar.

### Importar

1. Entra con la cuenta de la instancia y abre **Redes de la instancia**, **Importar red**
   (`/admin/networks/import`).
2. Elige el archivo. Si tiene contraseña, la página la pide enseguida.
3. Escribe el correo de quien administrará allí la red. No puede ser una cuenta de las que gestionan la
   instancia. Un archivo con contraseña solo lo puede abrir e importar la cuenta que empezó su subida: desde
   otra, súbelo de nuevo.
4. Pulsa **Importar** y **deja la página abierta** mientras sube. Si se corta la conexión, se reintenta; si
   pulsas **Parar la subida**, al pulsar **Importar** de nuevo sigue por donde iba.
5. Una contraseña equivocada se dice tras enviar la primera parte, y puedes probar otra vez sin reenviar el
   archivo. A las **10 contraseñas equivocadas** el archivo se borra del servidor. Una subida sin terminar se
   borra un día después de su última parte.
6. Cuando el archivo ha llegado, la importación sigue sola. La página dice por dónde va. Si la dirección de la
   red ya está en uso aquí, envía el archivo de nuevo y escribe otra en el campo que aparece.
7. La invitación llega por correo a quien administrará; donde no hay correo, el enlace se muestra una sola vez.

Nadie puede usar la red hasta que está entera. Si algo falla, no queda nada: ni una fila ni un archivo. Un archivo
dañado, cortado o cambiado se rechaza. En un archivo con contraseña, no siempre se puede distinguir una
contraseña equivocada de un comienzo de archivo dañado.

## 3. Volver a poner lo que no viaja

Quien recibe la invitación la acepta y después:

- **Miembros.** Aparecen como pendientes de entrar, con su correo y sus roles, y sin acceso. Abre los miembros de
  la red y pulsa **Invitar a todos**, o invita de uno en uno. Lee el aviso antes de invitar a quien
  administraría. Se puede corregir una dirección o descartar a alguien. Un miembro llamado `system`, `system:…` o
  `instance-admin` hace que se rechace el archivo entero: cámbiale el nombre en el origen antes de exportar.
- **Sistemas externos.** Sus direcciones viajan, legibles dentro del archivo; sus secretos de firma no. Abre
  **Configuraciones**, **Sistemas externos**, crea el secreto nuevo de cada uno, ponlo en tu sistema y confirma con el
  PIN y la prueba. Hasta entonces no se les envía nada. El PIN llega por correo: si ni el destino ni la red
  envían correo, no se puede crear el secreto ni confirmar el sistema. Los ajustes de correo de una red no
  viajan, así que configura antes el correo (**Configuraciones**, **Correo**).
- **Claves de API de los agentes** y sus conexiones (Claude, ChatGPT): crea otras.
- **Webhooks** a los que se suscribieron los agentes.
- **Enlaces abiertos de formularios**: crea otros. Lo ya enviado está.
- **Clave de IA, ajustes del modelo, correo y límites** de la red.
- **Las importaciones de documentos pendientes** llegan como fallidas: vuelve a cargar esos documentos. Los
  trabajos que tenía un agente o un sistema quedan libres.
- Una red que estaba **suspendida** llega **activa**: vuelve a suspenderla si lo necesitas.

Tampoco viajan las cuentas, las sesiones ni los secretos de un solo uso. La búsqueda por palabras funciona
enseguida y la búsqueda por significado cuando se han reconstruido los índices, cosa que la página indica.

## Si vuelves a una versión anterior

Actualizar solo añade cosas a la base de datos, así que la versión anterior arranca. Si esa versión no importa:

- Espera a que terminen las importaciones, o cancélalas, antes de volver.
- Una red ya importada sigue funcionando. No se puede invitar a los miembros pendientes hasta que actualices de
  nuevo.
- Las exportaciones hechas siguen guardadas hasta que actualices de nuevo, que borra las caducadas, o borres su
  red.
