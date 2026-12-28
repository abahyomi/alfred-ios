# Alfred, asistente de voz para iPhone

App nativa en español. Di «Alfred» y tu pregunta, o toca el micrófono, y te responde en voz alta.

| Pregunta | De dónde sale la respuesta |
| --- | --- |
| «¿Qué tareas tengo hoy?» | App Recordatorios del iPhone |
| «¿Qué eventos importantes hay esta semana?» | App Calendario, con las cuentas que ya tengas en ella |
| «¿Va a llover mañana?», «¿Qué tiempo hace en Madrid?» | Open-Meteo |
| «Dame un resumen del día» | Todo lo anterior |
| «Recuérdame llamar a Ana mañana a las cinco» | Crea el recordatorio, con aviso |
| Preguntas libres | Apple Intelligence, solo con iOS 26 o posterior y un iPhone compatible |

El calendario del iPhone no guarda qué eventos son importantes. Alfred considera importantes los que tienen aviso,
invitados o duran todo el día. Si no hay ninguno, te los cuenta todos.

## Cómo se activa

- **Con la app abierta:** di «Alfred, ¿qué tareas tengo hoy?». Deja de escuchar cuando terminas la frase, responde y
  vuelve a esperar su nombre. Mientras espera, la pantalla no se apaga sola y iOS muestra el punto naranja del micrófono.
- **Con la app cerrada o el iPhone bloqueado:** iOS no permite que una app espere su nombre. Di «Oye Siri, hablar con Alfred».
- El botón de la oreja, arriba a la derecha, activa o desactiva la espera del nombre.

## La voz

Toca el botón de arriba a la izquierda para oír las voces en español de tu dispositivo y elegir una. Si no eliges,
Alfred usa la masculina más natural. iOS puede traer solo voces de mujer; descargar otras es gratis:

1. Abre **Ajustes > Accesibilidad > Lectura y voz > Voces** (en iOS 17 y 18, **Contenido leído** en lugar de **Lectura y voz**).
2. Entra en **Español** y descarga las que te gusten, en calidad **mejorada** o **premium** si aparece.
3. Vuelve a Alfred y elígela. Las voces de Siri no aparecen, porque Apple no las comparte con otras apps.

## Lo que cuesta

Nada, dentro de estos límites:

- **Compilar:** GitHub incluye 12 dólares al mes de uso gratuito en repositorios privados, unos 190 minutos de Mac.
  Sin tarjeta guardada en GitHub, al agotarlos se detiene y no cobra.
- **Instalar:** con un Apple ID gratuito la app caduca a los 7 días y hay que renovarla desde el PC. No se borra nada:
  tus tareas y eventos están en las apps de Apple. Evitarlo exige la cuenta de desarrollador de Apple, que es de pago.
- **Clima:** Open-Meteo es gratis para uso personal, sin publicidad ni suscripciones.

## Instalarla desde Windows

Necesitas un iPhone con iOS 17 o un iPad con iPadOS 17, o posteriores, y su cable. En el iPad los pasos son los mismos.

1. Descarga [Alfred.ipa](https://github.com/abahyomi/alfred-ios/raw/descargas/Alfred.ipa) con tu sesión de GitHub iniciada.
2. Instala iTunes e iCloud desde la web de Apple. Las versiones de Microsoft Store no sirven.
3. Instala [Sideloadly](https://sideloadly.io/). No es de Apple. Según sus autores, tu contraseña solo se envía a Apple,
   pero puedes crear un Apple ID aparte para esto si lo prefieres.
4. Conecta el iPhone, pulsa **Confiar** en su pantalla y arrastra `Alfred.ipa` a Sideloadly.
   Escribe tu Apple ID, deja activada la renovación automática y pulsa **Start**.
5. En el iPhone, abre **Ajustes > General > VPN y gestión de dispositivos** y confía en tu Apple ID.
6. Activa **Ajustes > Privacidad y seguridad > Modo de desarrollador** y reinicia.
7. Abre Alfred y acepta los permisos de micrófono, voz, calendario, recordatorios y ubicación.

Para renovarla, deja Sideloadly abierto en el PC y conecta el iPhone por cable antes de que pasen los 7 días.

## Privacidad

No hay servidor propio. Al preguntar por el clima, Open-Meteo recibe la ciudad o tu ubicación redondeada a 1 km.
Mientras espera su nombre, el sonido no sale del iPhone. Si tocas el micrófono y el iPhone no tiene el idioma
descargado, esa pregunta la transcribe Apple.

## Para desarrollar

- `Core/`: comprensión de frases y redacción de respuestas. Se prueba en cualquier sistema con `swift test --package-path Core`.
- `App/`: pantalla, voz, calendario, recordatorios y clima. Solo compila en macOS.
- `project.yml`: definición del proyecto para XcodeGen.
- `UITests/`: recorrido por la app en el simulador. Se lanza a mano desde **Actions > Probar en el simulador**.
