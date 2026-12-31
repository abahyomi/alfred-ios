# La memoria compartida de Alfred

Los dispositivos comparten una carpeta llamada `Alfred` en el iCloud Drive de la persona. No hay servidor.

Cada dispositivo escribe un único archivo, `<identificador>.json`, y solo lee los de los demás. Así no hay conflictos: iCloud nunca
ve dos cambios del mismo archivo. La memoria común se calcula al leer, uniendo todos los documentos.

La implementan `Core/Sources/AlfredCore/SharedMemory.swift` y `App/SharedFolder.swift` en iPhone y iPad, y `Windows/core/memory.js` y
`Windows/shared-folder.js` en Windows. Un cambio de formato hay que hacerlo en los dos lados.

## El documento

```json
{
  "format": 1,
  "device": { "id": "…", "name": "el iPhone", "kind": "iphone" },
  "updatedAt": "2026-12-28T10:30:00Z",
  "clearedAt": null,
  "messages": [{ "id": "…", "author": "person", "text": "¿Qué hora es?", "at": "2026-12-28T10:30:00Z", "sources": [{ "title": "…", "url": "https://…" }] }],
  "reminders": [{ "id": "…", "title": "Comprar pan", "due": "2026-12-28T17:00:00Z", "hasTime": true, "isDone": false, "isDeleted": false, "changedAt": "2026-12-28T10:30:00Z" }],
  "changes": [
    { "id": "…", "kind": "task", "title": "Llamar", "due": null, "hasTime": false, "isDone": true, "isDeleted": false, "changedAt": "…" },
    { "id": "…", "kind": "event", "title": "Dentista", "start": "…", "end": "…", "isAllDay": false, "isDeleted": false, "changedAt": "…" }
  ],
  "alarms": [{ "id": "…", "title": "", "at": "2026-12-29T07:00:00Z", "days": [1, 2, 3, 4, 5], "device": "…", "isOn": true, "changedAt": "…" }],
  "lessons": [
    { "id": "…", "kind": "fact", "trigger": "", "text": "Mi madre se llama Ana", "isDeleted": false, "changedAt": "…" },
    { "id": "…", "kind": "order", "trigger": "modo trabajo", "text": "dime mis eventos y el tiempo", "isDeleted": false, "changedAt": "…" }
  ],
  "agenda": {
    "readAt": "2026-12-28T10:30:00Z",
    "events": [{ "id": "…", "title": "Dentista", "start": "…", "end": "…", "isAllDay": false, "isImportant": true }],
    "tasks": [{ "id": "…", "title": "Llamar", "due": null, "hasTime": false }]
  },
  "chats": { "messages": [{ "sender": "Ana", "group": null, "text": "Hola", "at": "…" }], "toldAt": "…" }
}
```

- `kind` es `iphone`, `ipad` o `windows`. `author` es `person` o `assistant`.
- Las fechas van en ISO 8601, en UTC y sin milésimas. Lo que falta puede ser `null` o no estar.
- Un archivo que no se puede leer se ignora y sigue valiendo lo último que se leyó de él: puede estar a medio bajar.

## Cómo se une

- **Conversación:** todos los mensajes por orden de hora, los 200 últimos. Se descartan los anteriores al `clearedAt` más reciente.
- **Recordatorios** (`reminders`): solo los pedidos en un ordenador. De cada uno vale el `changedAt` más reciente.
- **Cambios** (`changes`), **alarmas** (`alarms`) y **lo aprendido** (`lessons`): de cada uno vale el `changedAt` más reciente.
- **Agenda:** la escriben el iPhone y el iPad, porque Windows no puede leer Calendario ni Recordatorios. Vale la de `readAt` más reciente.
- **WhatsApp** (`chats`): los mensajes de todos, de los últimos tres días. Son nuevos los posteriores al `toldAt` más reciente, que es la hora del
  último mensaje que Alfred ha contado en cualquier dispositivo.

## Un recordatorio pedido en el ordenador

1. Windows lo apunta en su `reminders`.
2. El primer iPhone o iPad que abra Alfred lo crea en la app Recordatorios, con `Ref: <id>` en las notas, y lo copia en su `reminders`.
3. El otro dispositivo de Apple ve esa copia y no lo crea: se lo trae iCloud. Si los dos lo crean a la vez, borran el mismo repetido.
4. Si se completa, se cambia o se borra en la app Recordatorios, el dispositivo que lo ve lo anota con un `changedAt` nuevo.

Al borrarlo desde el ordenador lleva `isDeleted` y también `isDone`, para que una versión antigua al menos lo quite de la lista.

## Un cambio pedido en el ordenador

`changes` lleva los eventos nuevos y lo que se cambia o se borra de algo que nació en Calendario o Recordatorios. Cada entrada dice cómo
tiene que quedar, no qué ha cambiado.

1. Windows lo apunta en su `changes` y lo aplica por su cuenta sobre la agenda que conoce.
2. El primer iPhone o iPad que lo ve lo aplica y copia la entrada, con el mismo `changedAt`, en su `changes`. Esa copia es el acuse.
3. Con el acuse y una agenda leída después, Windows vuelve a fiarse solo de la agenda.

- El `id` de los eventos y las tareas de la agenda lo elige el iPhone o el iPad, y el ordenador lo devuelve tal cual. En un evento que se
  repite distingue cada repetición, y el cambio vale solo para esa.
- Un evento creado en el ordenador lleva `Ref: <id>` en las notas, y en la agenda aparece con ese mismo `id`.
- Un iPhone o iPad que sabe aplicar cambios escribe siempre `changes`, aunque esté vacío. Si falta, Windows avisa a la persona.

## Las alarmas

Suenan en el dispositivo en el que se pidieron (`device`). Las de un ordenador las pone además el iPhone, porque el ordenador puede estar
apagado. `days` va del 1, el lunes, al 7; vacío, suena una sola vez en `at`. Si se repite, de `at` solo vale la hora. Cualquier dispositivo
puede cambiar una alarma ajena escribiéndola en su documento con un `changedAt` nuevo; borrarla es `isOn: false`.

## Lo aprendido

`lessons` guarda lo que la persona enseña hablando: datos (`fact`) y órdenes nuevas (`order`), que hacen lo que dice `text` cuando ella dice
`trigger`. Cualquier dispositivo puede cambiar u olvidar algo ajeno escribiéndolo en su documento con un `changedAt` nuevo. Las reglas están
en `Lessons.swift` y `Windows/core/lessons.js`, y sus frases de prueba en `Windows/test/lessons.json`. Va sin cifrar, como lo demás.
