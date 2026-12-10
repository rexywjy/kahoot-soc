// Automatic answer time limits, from the words in a question and its choices.
// The server reads the settings from environment variables; the quiz editor
// uses the same formula to fill in each question's time limit.
export const AUTO_TIME_DEFAULTS = { base: 10, perQuestionWord: 0.4, perOptionWord: 0.4, roundTo: 5, min: 10, max: 60 };
export const AUTO_TIME_ENV = {
  base: 'AUTO_TIME_BASE', perQuestionWord: 'AUTO_TIME_PER_QUESTION_WORD', perOptionWord: 'AUTO_TIME_PER_OPTION_WORD',
  roundTo: 'AUTO_TIME_ROUND_TO', min: 'AUTO_TIME_MIN', max: 'AUTO_TIME_MAX',
};
const LIMITS = { base: [0, 300], perQuestionWord: [0, 10], perOptionWord: [0, 10], roundTo: [1, 60], min: [5, 300], max: [5, 300] };

export function autoTimeConfig(env = {}) {
  const config = {};
  for (const [key, name] of Object.entries(AUTO_TIME_ENV)) {
    const raw = env[name], value = raw === undefined || raw === '' ? AUTO_TIME_DEFAULTS[key] : Number(raw), [low, high] = LIMITS[key];
    if (!Number.isFinite(value) || value < low || value > high || (['roundTo', 'min', 'max'].includes(key) && !Number.isInteger(value))) {
      throw new Error(`${name} must be ${['roundTo', 'min', 'max'].includes(key) ? 'a whole number' : 'a number'} from ${low} to ${high} (got "${raw}").`);
    }
    config[key] = value;
  }
  if (config.min > config.max) throw new Error(`${AUTO_TIME_ENV.min} (${config.min}) cannot be more than ${AUTO_TIME_ENV.max} (${config.max}).`);
  return config;
}

export const countWords = text => String(text ?? '').trim().split(/\s+/).filter(Boolean).length;

// base + words × per-word seconds, rounded up to the next multiple of
// roundTo, kept within min–max.
export function autoDuration(question, config = AUTO_TIME_DEFAULTS) {
  const optionWords = (question.options ?? []).reduce((sum, option) => sum + countWords(option), 0);
  const raw = Math.round((config.base + countWords(question.text) * config.perQuestionWord + optionWords * config.perOptionWord) * 100) / 100;
  const rounded = Math.ceil(raw / config.roundTo) * config.roundTo;
  return Math.min(config.max, Math.max(config.min, rounded));
}
