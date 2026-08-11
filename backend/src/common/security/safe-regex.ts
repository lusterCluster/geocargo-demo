const MAX_PATTERN_LENGTH = 120;
const MAX_INPUT_LENGTH = 2000;
const NESTED_QUANTIFIER = /(\((?:[^()]|\([^()]*\))*\)|\[[^\]]*\]|\\?.)[*+{][^}]*\}?[*+]/;

export function isSafePattern(pattern: string): boolean {
  if (pattern.length > MAX_PATTERN_LENGTH) return false;
  if (NESTED_QUANTIFIER.test(pattern)) return false;
  if ((pattern.match(/\(/g)?.length ?? 0) > 8) return false;
  return true;
}

export function safeRegexTest(pattern: string, input: string, flags = 'i'): boolean {
  if (!isSafePattern(pattern)) return false;

  const sample = input.slice(0, MAX_INPUT_LENGTH);
  const started = Date.now();

  try {
    const result = new RegExp(pattern, flags).test(sample);
    if (Date.now() - started > 50) return false;
    return result;
  } catch {
    return false;
  }
}
