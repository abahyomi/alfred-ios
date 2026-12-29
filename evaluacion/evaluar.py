"""Mide cuánto entiende un modelo pequeño: qué intención elige para cada frase de frases.json, y cuánto tarda.
Uso: evaluar.py <nombre del modelo> <carpeta de salida>, con llama-server en el puerto 8080."""
import json, pathlib, sys, time, urllib.request

HERE = pathlib.Path(__file__).parent
MEANINGS = {
    "reminder": "quiere que se le recuerde o apunte algo",
    "newEvent": "quiere apuntar una cita o cuenta que ha quedado con alguien",
    "alarm": "quiere que suene una alarma o que se le despierte",
    "alarms": "pregunta qué alarmas tiene",
    "tasks": "pregunta por sus tareas, lo que tiene pendiente o por hacer",
    "events": "pregunta por sus citas, reuniones o con quién ha quedado",
    "agenda": "pregunta en general cómo tiene el día o la semana",
    "weather": "el tiempo que hace o hará, qué ropa ponerse o si llevar paraguas",
    "mail": "sus correos",
    "whatsapp": "sus mensajes",
    "time": "la hora",
    "date": "la fecha o el día que es hoy",
    "find": "pregunta por una cosa concreta que tiene apuntada",
    "change": "cambia la fecha o la hora de algo apuntado",
    "delete": "quita o cancela algo apuntado, o ya no va",
    "complete": "ya ha hecho una tarea",
    "advice": "pide consejo sobre su día, comparar u organizarse",
    "knowledge": "una pregunta sobre el mundo o una explicación",
    "chat": "charla, saludos, emociones, chistes o escribir textos",
    "help": "pregunta qué sabe hacer Alfred o para qué sirve",
    "end": "quiere terminar la conversación",
    "impossible": "manejar aparatos, llamar por teléfono, comprar o mandar mensajes",
}
EXAMPLES = [
    ("¿con quién he quedado el viernes?", "events", "", "el viernes"),
    ("¿se me pasa algo por hacer?", "tasks", "", ""),
    ("¿cómo pinta el día?", "agenda", "", "hoy"),
    ("¿salgo con chaqueta?", "weather", "", ""),
    ("tengo médico mañana a las once", "newEvent", "médico", "mañana a las once"),
    ("que no se me pase llamar a Luis esta tarde", "reminder", "llamar a Luis", "esta tarde"),
    ("necesito estar en pie a las siete", "alarm", "", "a las siete"),
    ("al final no voy al dentista", "delete", "dentista", ""),
    ("lo del médico al final es a las seis", "change", "médico", "a las seis"),
    ("ya he comprado el pan", "complete", "comprar pan", ""),
    ("¿a qué hora era lo del médico?", "find", "médico", ""),
    ("¿me ha llegado algo al buzón?", "mail", "", ""),
    ("¿por qué el cielo es azul?", "knowledge", "por qué el cielo es azul", ""),
    ("¿me da tiempo a ir al gimnasio antes de la reunión?", "advice", "", ""),
    ("estoy cansado", "chat", "", ""),
    ("con esto ya tengo bastante", "end", "", ""),
]
ACCEPTED = {
    "events": {"events", "agenda", "find"}, "tasks": {"tasks", "agenda"}, "summary": {"agenda", "events", "tasks", "advice"},
    "weather": {"weather"}, "mail": {"mail"}, "chats": {"whatsapp"}, "alarms": {"alarms"}, "createAlarm": {"alarm"},
    "createReminder": {"reminder"}, "createEvent": {"newEvent"}, "change": {"change", "delete", "complete"}, "time": {"time"},
    "date": {"date"}, "help": {"help"}, "stop": {"end"}, "question": {"knowledge"},
}
RULES = (
    "Interpretas lo que una persona le dice en español a Alfred, su asistente de voz. No respondes: eliges qué quiere. "
    "Guíate por el sentido, no por las palabras exactas. Contesta en JSON con intent, what (el asunto, sin fecha ni hora) y when "
    "(la fecha y la hora con las palabras de la persona, o vacío).\n\nIntenciones:\n"
    + "\n".join(f"- {name}: {meaning}" for name, meaning in MEANINGS.items())
)
TEXT = {"type": "string", "maxLength": 80}
SCHEMA = {
    "type": "object", "properties": {"intent": {"enum": list(MEANINGS)}, "what": TEXT, "when": TEXT},
    "required": ["intent", "what", "when"], "additionalProperties": False,
}


def ask(phrase):
    messages = [{"role": "system", "content": RULES}]
    for said, intent, what, when in EXAMPLES:
        messages += [{"role": "user", "content": said},
                     {"role": "assistant", "content": json.dumps({"intent": intent, "what": what, "when": when}, ensure_ascii=False)}]
    messages.append({"role": "user", "content": phrase})
    body = {"messages": messages, "temperature": 0, "max_tokens": 120, "cache_prompt": True, "chat_template_kwargs": {"enable_thinking": False},
            "response_format": {"type": "json_schema", "json_schema": {"name": "accion", "strict": True, "schema": SCHEMA}}}
    request = urllib.request.Request("http://127.0.0.1:8080/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
    with urllib.request.urlopen(request, timeout=300) as response:
        return json.loads(json.load(response)["choices"][0]["message"]["content"])


def main():
    model, folder = sys.argv[1], pathlib.Path(sys.argv[2])
    folder.mkdir(parents=True, exist_ok=True)
    ask("hola")
    rows, times = [], []
    for kind, phrases in json.loads((HERE / "frases.json").read_text()).items():
        for phrase in phrases:
            start = time.time()
            try:
                answer = ask(phrase)
            except Exception as error:
                answer = {"intent": f"ERROR {error}"}
            times.append(time.time() - start)
            rows.append({"kind": kind, "phrase": phrase, "ok": answer["intent"] in ACCEPTED[kind], **answer})
    good = sum(row["ok"] for row in rows)
    times.sort()
    summary = f"{model}: {good}/{len(rows)}, mediana {times[len(times) // 2]:.1f} s, peor {times[-1]:.1f} s"
    (folder / f"{model}.json").write_text(json.dumps({"summary": summary, "rows": rows}, ensure_ascii=False, indent=1))
    print(f"::notice::{summary}")


main()
