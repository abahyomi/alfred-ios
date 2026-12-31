# Alfred para Windows

La misma cara, voz y forma de entender que en iPhone y iPad, con la memoria compartida por iCloud Drive ([formato](../MEMORIA.md)).

## Instalarlo

1. Instala iCloud para Windows, inicia sesión con la misma cuenta de Apple y activa **iCloud Drive**. Si ya lo tienes por Sideloadly, usa ese.
2. Abre `Instalar-Alfred.exe`. Windows puede avisar de que no conoce al editor, porque firmar programas es de pago: **Más información > Ejecutar de todas formas**.
3. Acepta el micrófono si Windows lo pregunta. Alfred crea la carpeta `Alfred` en iCloud Drive.
4. En el iPhone y el iPad: **Alfred > Ajustes > Memoria compartida > Elegir la carpeta** y elige `Alfred` en iCloud Drive.

## Qué hace distinto

- Escucha su nombre también con la ventana cerrada, mientras siga junto al reloj. El botón de la oreja lo desactiva.
- **Ctrl + Mayús + Espacio** le habla desde cualquier programa.
- Oye y habla sin internet, con [Zipformer de Kroko](https://github.com/k2-fsa/sherpa-onnx) y davefx de Piper.
- Crea, cambia y borra recordatorios, eventos y alarmas de viva voz. Antes de borrar pregunta siempre.
- Aprende los datos y las órdenes que se le enseñan de viva voz («aprende que…», «cuando diga…, …»), y los comparte con los demás.
- Los avisos llevan botones («Hecho», «En 10 minutos», «En 1 hora») y una casilla para escribir otra hora.
- Las alarmas suenan aquí si el ordenador está encendido y sin suspender. Se apagan con el botón, tocando la cara o con «Alfred, para».
- Avisa de los recordatorios con hora mientras está en marcha. Se abre solo al encender el ordenador; se quita en los ajustes.
- No puede leer Calendario ni Recordatorios de Apple: sabe lo que dejó escrito el iPhone o el iPad la última vez que se abrió Alfred.
- Lo que se pide o se cambia aquí llega al iPhone cuando se abre Alfred allí o cuando iOS lo despierta, sin hora fija. Para cambiar eventos hace falta allí una versión que los entienda.
- **Inteligencia propia:** en **Ajustes > Inteligencia propia** se descarga una vez un modelo gratuito que funciona dentro del ordenador, sin internet. Con él entiende las frases por su sentido, charla, aconseja con la agenda y lee Wikipedia para contestar. Con 12 GB de memoria o más usa Gemma 4 E2B (3,1 GB de disco); con 8 GB, Qwen3 1.7B (1,1 GB), que en vez de aconsejar dice lo que hay ese día porque es más pequeño y se inventaba citas. Los dos tienen licencia Apache 2.0. Con menos memoria, o sin descargarlo, entiende solo con las reglas.
- **Inteligencia de internet:** apagada hasta que se pega una clave gratuita de Cloudflare en los ajustes. Recibe lo que se le dice a Alfred, pero no la agenda, los correos, los mensajes ni lo aprendido.

## Para desarrollar

`npm ci`, `node preparar-modelos.js` y `npm start`. `npm test` prueba la lógica en cualquier sistema.
GitHub Actions compila el instalador, lo prueba en Windows y lo deja partido en la rama `descargas-windows`.

- `core/`: traducción de `Core/` de Swift. Si cambia una regla hay que cambiarla en los dos lados; las pruebas son las mismas.
- `main.js`: ventana, icono junto al reloj y avisos. `engine.js`: oído y voz, en un proceso aparte. `ui/`: la pantalla.
- `brain.js`: descarga y abre el modelo. `mind.js`: el modelo, en otro proceso. `core/meaning.js`: qué se le pregunta para entender una frase. `core/talk.js`: para conversar.
- `evaluacion/`, en la raíz: mide cuántas frases entiende cada modelo junto con las reglas. `nuevas.json` no se usa para afinar nada: sirve para comprobar.
