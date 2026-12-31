# Alfred, asistente de voz para iPhone

App nativa en español. Di «Alfred» y tu pregunta, o toca el micrófono, y te responde en voz alta.

| Pregunta | De dónde sale la respuesta |
| --- | --- |
| «¿Qué tareas tengo hoy?» | App Recordatorios del iPhone |
| «¿Qué eventos importantes hay esta semana?» | App Calendario, con las cuentas que ya tengas en ella |
| «¿Va a llover mañana?», «¿Qué tiempo hace en Madrid?» | Open-Meteo |
| «Dame un resumen del día» | Todo lo anterior |
| «Recuérdame llamar a Ana mañana a las cinco» | Crea el recordatorio y te avisa a su hora |
| «¿Tengo correos importantes?», «léeme los correos de hoy», «mira mi correo del trabajo» | Gmail, con una contraseña de aplicación |
| «¿Tengo WhatsApps?», «¿quién me ha escrito?» | Las notificaciones de WhatsApp del iPhone (iOS 27) |
| «Ponme una cita con el dentista el jueves a las 10», «pásala al viernes», «borra la cita» | Crea, cambia o borra eventos en Calendario |
| «Cambia el recordatorio de regar las plantas a las 12», «marca comprar pan como hecho» | Cambia, borra o completa en Recordatorios |
| «Despiértame a las 7 de lunes a viernes», «¿qué alarmas tengo?», «borra la alarma de las 7» | Alarmas de iOS (26 o posterior) |
| «¿Quién ganó el Mundial de 2010?», «busca en Google recetas de paella» | Internet, con Exa o Wikipedia |

El calendario del iPhone no guarda qué eventos son importantes. Alfred considera importantes los que tienen aviso,
invitados o duran todo el día. Si no hay ninguno, te los cuenta todos.

## Recordatorios

Se guardan en la app Recordatorios y a su hora te avisa Alfred con una notificación, también cerrado o con el dispositivo
bloqueado. La primera vez hay que aceptar las notificaciones.

Para que avisen el iPhone y el iPad, los dos necesitan la misma cuenta de Apple, con Recordatorios activado en Ajustes >
tu nombre > iCloud, y las notificaciones de la app Recordatorios permitidas. En el otro dispositivo avisa Recordatorios, y también
Alfred si se ha abierto o iOS lo ha despertado después de pedirlo. Por eso el aviso puede llegar dos veces. Sin conexión, solo
avisa el dispositivo en el que lo pediste.

Al mantener pulsada la notificación salen «Hecho», «En 10 minutos», «En 1 hora» y «Responder», donde puedes escribir
«mañana a las 9», «hecho» o «bórralo». La notificación de la app Recordatorios, en el otro dispositivo, tiene sus propios botones.

Antes de borrar algo, Alfred pregunta. De un evento que se repite, cambia o borra solo esa vez.

Si no dices la hora:

- «Por la mañana» son las 9:00; «al mediodía», las 12:00; «por la tarde», las 17:00; «por la noche», las 21:00.
- «En un ratito» o «enseguida» son 10 minutos; «en un rato», 30; «luego» o «más tarde», 2 horas.
- Sin ninguna pista, te la pregunta. Si no contestas en 20 segundos o te da igual, elige la primera de las 9:00, las 17:00 o
  las 21:00 que quede a más de una hora, y te lo dice.

## Cómo te entiende

Las frases evidentes («¿qué tareas tengo hoy?») se resuelven con reglas, al momento. Con las demás, si el dispositivo tiene Apple Intelligence
(iPhone 15 Pro o posterior, iPad con chip M1 o posterior o A17 Pro, con iOS 26), decide ese modelo por el sentido, lo que se acaba de hablar y lo
que le has enseñado: «¿con quién he quedado?», «al final no voy al dentista». También aconseja con tu agenda, tus tareas
y el tiempo («¿me da tiempo a ir al gimnasio antes de la reunión?»), charla y escribe textos. Es gratuito y no envía nada fuera. Hay que tener activado
**Ajustes > Apple Intelligence y Siri**. En un iPhone sin Apple Intelligence, como el 14, se
puede descargar una **inteligencia propia** en los ajustes de Alfred: Qwen3 1.7B (1,1 GB, licencia Apache 2.0), que se mueve con
[llama.cpp](https://github.com/ggml-org/llama.cpp) dentro del teléfono. Sin ninguna de las dos, se usan solo las reglas.

Quien quiera más puede encender en los ajustes la **inteligencia de internet**: Gemma 4 26B en Cloudflare Workers AI, con una clave gratuita propia
(10.000 «neuronas» al día). Recibe lo que se le dice a Alfred, pero nunca la agenda, los correos, los mensajes ni lo que se le ha enseñado; los consejos
sobre el día los sigue pensando el dispositivo. Si falla o se acaba lo gratuito, Alfred sigue con la inteligencia del dispositivo.

Si se equivoca, corrígele: «no, me refiero a mis citas». Lo hace y pregunta si lo recuerda para la próxima vez.

## Qué puede aprender

- **Datos:** «aprende que mi madre se llama Ana», y después «¿cómo se llama mi madre?». Un dato nuevo sobre lo mismo sustituye al anterior.
- **Órdenes:** «cuando diga modo trabajo, dime mis eventos y el tiempo». Solo pueden juntar cosas que Alfred ya sabe hacer, y ninguna que
  borre, cambie o envíe algo. «Cuando diga eso, …» sirve para lo que acabas de decir y no entendió.
- **Repasarlo y olvidarlo:** «¿qué has aprendido?», «olvida lo de mi madre», o en **Ajustes > Lo que he aprendido**.

Se guarda en el dispositivo y, con la memoria compartida, sin cifrar en tu iCloud Drive: no le enseñes contraseñas.

## Cómo se activa

- **Con la app abierta:** di «Alfred, ¿qué tareas tengo hoy?». Responde y sigue escuchando, para que puedas
  continuar sin repetir su nombre. También empieza con «buenos días», «buenas tardes» o «buenas noches», aunque no digas su
  nombre. Termina cuando le dices «gracias», «perfecto», «chao», «para» o «adiós», o al tocar el botón. Mientras habla
  no te oye: toca la cara para interrumpirle. Mientras escucha, la pantalla no se apaga sola y iOS muestra el punto naranja del micrófono.
- **En segundo plano o con la pantalla bloqueada:** si dejas Alfred abierto y pasas a otra app o bloqueas el dispositivo, sigue
  respondiendo a su nombre. Usa un oído propio incluido en la app, porque el de Apple no funciona ahí. Si nadie habla en 15 segundos,
  o lo que oye no parece para él, termina la conversación. Gasta más batería, y se quita en los ajustes de Alfred.
- **Deja de oírte** si cierras Alfred deslizándolo, si reinicias o si iOS lo cierra por falta de memoria. Una llamada u otra app
  que use el micrófono también puede cortarlo: si no consigue volver, te avisa con una notificación. Ábrelo para que siga.
- **Con la app cerrada del todo:** di «Oye Siri, hablar con Alfred».
- El botón de la oreja, arriba a la derecha, activa o desactiva la espera del nombre.

## Correo y WhatsApp

**Gmail:** activa la verificación en dos pasos de tu cuenta de Google, crea una
[contraseña de aplicación](https://myaccount.google.com/apppasswords) y pégala en los ajustes de Alfred, en cada dispositivo. Admite varias
cuentas. Lo importante lo decide Gmail. Alfred abre la bandeja en modo de solo lectura: no marca, manda ni borra nada. La contraseña se guarda
cifrada en el dispositivo y no se comparte.

**WhatsApp:** Alfred no entra en tu cuenta. Una automatización de Atajos (iOS 27) le pasa el texto de cada notificación, siguiendo los pasos de sus
ajustes. No conoce los mensajes antiguos, las fotos, los audios ni los chats silenciados. Los mensajes se guardan tres días en el
dispositivo y, si compartes la memoria, en tu iCloud Drive, para que el iPad y los ordenadores también puedan leértelos.

Lo que Alfred te lee queda en la conversación y, si compartes la memoria, en tu iCloud Drive.

## Buscar en internet

Google no ofrece ya una forma gratuita de consultar su buscador desde una app nueva. Alfred usa [Exa](https://exa.ai), que
busca en la web y redacta la respuesta con sus fuentes:

1. Crea una clave gratuita en [dashboard.exa.ai](https://dashboard.exa.ai/api-keys). No pide tarjeta.
2. En Alfred, abre los ajustes (la rueda dentada), pega la clave y guárdala.

Sin clave, Alfred responde con la Wikipedia en español. Si el dispositivo tiene Apple Intelligence, también la usa.

## La voz

Alfred habla con una versión suavizada de «davefx», una voz masculina de [Piper](https://github.com/OHF-Voice/piper1-gpl)
grabada en español y de uso libre (CC0). Funciona sin internet. En los ajustes puedes cambiarla por una de las cinco de
[Supertonic 3](https://huggingface.co/Supertone/supertonic-3) (licencia OpenRAIL-M) o por cualquiera de las que tenga iOS. Las de Siri no aparecen, porque Apple no las comparte con otras apps.

## Lo que cuesta

Nada, dentro de estos límites:

- **Compilar:** GitHub incluye 12 dólares al mes de uso gratuito en repositorios privados, unos 190 minutos de Mac.
  Sin tarjeta guardada en GitHub, al agotarlos se detiene y no cobra.
- **Instalar:** con un Apple ID gratuito la app caduca a los 7 días y hay que renovarla desde el PC. No se borra nada:
  tus tareas y eventos están en las apps de Apple. Evitarlo exige la cuenta de desarrollador de Apple, que es de pago.
- **Búsqueda:** Exa incluye 10 dólares al mes, unas 2.000 preguntas. Sin tarjeta no puede cobrarte.
- **Clima:** Open-Meteo es gratis para uso personal, sin publicidad ni suscripciones.

## Instalarla desde Windows

Necesitas un iPhone con iOS 17 o un iPad con iPadOS 17, o posteriores, y su cable. En el iPad los pasos son los mismos.

1. Consigue `Alfred.ipa`. Está en la rama `descargas`, en dos partes porque GitHub no admite archivos tan grandes.
   Descárgalas y únelas en Windows con `copy /b Alfred.ipa.aa+Alfred.ipa.ab Alfred.ipa`.
2. Instala iTunes e iCloud desde la web de Apple. Las versiones de Microsoft Store no sirven.
3. Instala [Sideloadly](https://sideloadly.io/). No es de Apple. Según sus autores, tu contraseña solo se envía a Apple,
   pero puedes crear un Apple ID aparte para esto si lo prefieres.
4. Conecta el iPhone, pulsa **Confiar** en su pantalla y arrastra `Alfred.ipa` a Sideloadly.
   Escribe tu Apple ID, deja activada la renovación automática y pulsa **Start**.
5. En el iPhone, abre **Ajustes > General > VPN y gestión de dispositivos** y confía en tu Apple ID.
6. Activa **Ajustes > Privacidad y seguridad > Modo de desarrollador** y reinicia.
7. Abre Alfred y acepta los permisos de micrófono, voz, calendario, recordatorios y ubicación.

Para renovarla, deja Sideloadly abierto en el PC y conecta el iPhone por cable antes de que pasen los 7 días.

## Compartir la memoria con el ordenador

Hay una [versión para Windows](Windows/README.md). En **Ajustes > Memoria compartida**, elige la carpeta `Alfred` de tu iCloud Drive en
cada dispositivo. Compartirán la conversación, los recordatorios, las tareas y los eventos.

## Privacidad

No hay servidor propio. Si activas la memoria compartida, la conversación, las tareas y los eventos de los próximos dos meses se guardan
en tu iCloud Drive; si no, no salen del dispositivo. Las preguntas generales van a Exa o a Wikipedia, según hayas puesto clave o no; Exa puede
guardarlas para mejorar su servicio. Tus tareas y eventos no se envían a esos servicios. La clave se guarda en el llavero del dispositivo.
Al preguntar por el clima, Open-Meteo recibe la ciudad o tu ubicación redondeada a 1 km.
Mientras espera su nombre, el sonido no sale del iPhone. Si tocas el micrófono y el iPhone no tiene el idioma
descargado, esa pregunta la transcribe Apple.

## Para desarrollar

- `Core/`: comprensión de frases y redacción de respuestas. Se prueba en cualquier sistema con `swift test --package-path Core`.
- `App/`: pantalla, voz, calendario, recordatorios y clima. Solo compila en macOS.
- `preparar-voz.sh`: descarga los modelos de voz. Hay que ejecutarlo antes de XcodeGen.
- `project.yml`: definición del proyecto para XcodeGen.
- `UITests/`: recorrido por la app en el simulador. Se lanza a mano desde **Actions > Probar en el simulador**.
