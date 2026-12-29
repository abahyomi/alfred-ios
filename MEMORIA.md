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
  "reminders": [{ "id": "…", "title": "Comprar pan", "due": "2026-12-28T17:00:00Z", "hasTime": true, "isDone": false, "changedAt": "2026-12-28T10:30:00Z" }],
  "agenda": {
    "readAt": "2026-12-28T10:30:00Z",
    "events": [{ "title": "Dentista", "start": "…", "end": "…", "isAllDay": false, "isImportant": true }],
    "tasks": [{ "id": "…", "title": "Llamar", "due": null, "hasTime": false }]
  }
}
```

- `kind` es `iphone`, `ipad` o `windows`. `author` es `person` o `assistant`.
- Las fechas van en ISO 8601, en UTC y sin milésimas. Lo que falta puede ser `null` o no estar.
- Un archivo que no se puede leer se ignora y sigue valiendo lo último que se leyó de él: puede estar a medio bajar.

## Cómo se une

- **Conversación:** todos los mensajes por orden de hora, los 200 últimos. Se descartan los anteriores al `clearedAt` más reciente.
- **Recordatorios** (`reminders`): solo los pedidos en un ordenador. De cada uno vale el `changedAt` más reciente.
- **Agenda:** la escriben el iPhone y el iPad, porque Windows no puede leer Calendario ni Recordatorios. Vale la de `readAt` más reciente.

## Un recordatorio pedido en el ordenador

1. Windows lo apunta en su `reminders`.
2. El primer iPhone o iPad que abra Alfred lo crea en la app Recordatorios, con `Ref: <id>` en las notas, y lo copia en su `reminders`.
3. El otro dispositivo de Apple ve esa copia y no lo crea: se lo trae iCloud. Si los dos lo crean a la vez, borran el mismo repetido.
4. Si se completa, se cambia o se borra en la app Recordatorios, el dispositivo que lo ve lo anota con un `changedAt` nuevo.
