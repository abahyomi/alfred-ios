'use strict';
// Lo que se le pide al modelo del ordenador cuando hay que conversar, aconsejar o redactar una respuesta. Equivale a OpenQuestions.swift.

const ROLE = 'Eres Alfred, un asistente personal de voz. Hablas de tú y respondes en español de España, sin listas, ni formato, ni emojis, porque se lee en voz alta.';
const known = (facts) => facts && `Lo que la persona te ha enseñado, por si viene al caso:\n${facts}`;
const spoken = (context) => context && `Lo que acabáis de hablar:\n${context}`;
const ask = (instructions, parts, question) => ({
  system: `${ROLE} ${instructions}`, maxTokens: 350, prompt: [...parts.filter(Boolean), `La persona dice: ${question}`].join('\n\n'),
});

const chat = (text, { context, facts }) => ask('Sigue la conversación con naturalidad, simpatía y brevedad, en dos o tres frases. '
  + 'Si te cuenta cómo está o cómo le ha ido, créele, ponte en su lugar y dile algo amable. '
  + 'Si te pide un texto, una idea, un cálculo o una traducción, dáselo entero. No digas que has hecho algo en su agenda ni en sus aparatos, '
  + 'porque aquí solo conversas.', [known(facts), spoken(context)], text);

const advice = (text, agenda, { context, facts }) => ask('La persona te pide consejo sobre su día. Piensa con sus datos y contesta primero a lo que pregunta, '
  + 'en tres o cuatro frases, nombrando las horas y las cosas que cuentan. Usa solo esos datos: no inventes citas, tareas ni horas. '
  + 'Si falta un dato para decidir, dilo. No digas que has apuntado o cambiado nada.', [`Los datos de la persona:\n${agenda}`, known(facts), spoken(context)], text);

const NOT_FOUND = 'NO ESTÁ';
/** Con lo que dice Wikipedia: el modelo no contesta de memoria, porque es pequeño y se inventaría cosas. */
const answer = (question, information) => ask(`Responde en una o dos frases solo con la información que te doy. Si la respuesta no está en ella, contesta únicamente: ${NOT_FOUND}.`,
  [`Información de Wikipedia:\n${information}`], question);

/** Con la inteligencia de internet, que sabe bastante más. */
const open = (question, information) => ask('Responde en dos o tres frases. Si te doy información, básate en ella solo si responde a la pregunta. '
  + 'Si no sabes algo o depende de datos actuales, dilo.', [information && `Información de Wikipedia:\n${information}`], question);

/** Lo que se lee en voz alta, sin adornos. Null si no hay nada que decir. */
function clean(text) {
  const plain = (text ?? '').replace(/<think>[\s\S]*?(<\/think>|$)/g, '').replace(/[*#_`]/g, '').replace(/\p{Extended_Pictographic}\uFE0F?/gu, '').replace(/\s+/g, ' ').trim();
  return !plain || plain.toUpperCase().includes(NOT_FOUND) ? null : plain;
}

/** Los datos aprendidos, sin pasarse de lo que cabe. */
function notes(lessons) {
  const lines = [];
  for (const { text } of lessons.filter(({ kind }) => kind === 'fact').reverse()) {
    if (lines.join('\n').length + text.length > 1500) break;
    lines.push(`- La persona dice: ${text}`);
  }
  return lines.join('\n');
}

module.exports = { chat, open, advice, answer, clean, notes };
