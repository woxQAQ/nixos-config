// Five-field cron expressions, evaluated in local time.
//
// Three things a wall-clock scheduler needs live here: validate an expression,
// decide whether a calendar day is selected, and answer "when does this fire
// next, after t?".
//
// Fields are `minute hour day-of-month month day-of-week`. Each accepts `*`,
// numbers, three-letter names (JAN, MON), ranges, lists and `/step`; the
// `@hourly`-style macros are accepted whole. `?` is tolerated as `*` in the two
// day fields. Day-of-month and day-of-week follow the traditional rule when
// both are restricted: a day matches if either field selects it.
//
// Evaluation walks forward a whole field at a time (month → day → hour →
// minute), so it never scans minute by minute: a next fire costs a few dozen
// Date objects even for "0 0 29 2 *" (29 February).

export interface CronSpec {
  /** The expression as written, for display; a macro keeps its macro spelling. */
  source: string;
  minutes: ReadonlySet<number>;
  hours: ReadonlySet<number>;
  daysOfMonth: ReadonlySet<number>;
  months: ReadonlySet<number>;
  daysOfWeek: ReadonlySet<number>;
  /** False when the field starts with `*` or `?`, i.e. it selects every value. */
  dayOfMonthRestricted: boolean;
  dayOfWeekRestricted: boolean;
}

export type CronParseResult = { ok: true; spec: CronSpec } | { ok: false; error: string };

const MONTH_NAMES = [
  "JAN",
  "FEB",
  "MAR",
  "APR",
  "MAY",
  "JUN",
  "JUL",
  "AUG",
  "SEP",
  "OCT",
  "NOV",
  "DEC",
];
const DAY_NAMES = ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"];

/** Macros expand to their five-field equivalent before parsing. */
const MACROS: Record<string, string> = {
  "@hourly": "0 * * * *",
  "@daily": "0 0 * * *",
  "@midnight": "0 0 * * *",
  "@weekly": "0 0 * * 0",
  "@monthly": "0 0 1 * *",
  "@yearly": "0 0 1 1 *",
  "@annually": "0 0 1 1 *",
};

interface Field {
  name: string;
  min: number;
  max: number;
  /** Upper bound for `*` and `value/step` expansion when `max` includes an alias (day-of-week 7). */
  stepMax?: number;
  /** Three-letter names in ascending order, offset from `min`. */
  names?: string[];
}

const FIELDS: Field[] = [
  { name: "minute", min: 0, max: 59 },
  { name: "hour", min: 0, max: 23 },
  { name: "day-of-month", min: 1, max: 31 },
  { name: "month", min: 1, max: 12, names: MONTH_NAMES },
  // Day-of-week keeps both 0 and 7 for Sunday through parsing; they are folded
  // together once the field is complete, so "5-7" is Friday through Sunday,
  // while wildcard/step expansion stops at 6 so "1/2" does not pick up 7 (Sunday).
  { name: "day-of-week", min: 0, max: 7, stepMax: 6, names: DAY_NAMES },
];

const IS_DAY_FIELD = (field: Field) =>
  field.name === "day-of-month" || field.name === "day-of-week";

function rangeText(field: Field): string {
  const range = `${field.min}-${field.max}`;
  return field.names ? `${range}, or ${field.names.join("/")}` : range;
}

/** A number, or a three-letter name, read in the domain of `field`. */
function parseValue(text: string, field: Field): number | undefined {
  const named = field.names?.indexOf(text.toUpperCase()) ?? -1;
  if (named >= 0) return field.min + named;
  if (!/^\d+$/.test(text)) return undefined;
  const value = Number(text);
  if (value < field.min || value > field.max) return undefined;
  return value;
}

/** One field: a comma-separated list of `* | value | from-to`, each with an optional `/step`. */
function parseField(text: string, field: Field): { values: Set<number> } | { error: string } {
  const values = new Set<number>();
  for (const item of text.split(",")) {
    if (!item) {
      return { error: `the ${field.name} field has an empty list item in "${text}"` };
    }
    const [base = "", stepText, extra] = item.split("/");
    if (extra !== undefined) {
      return { error: `"${item}" carries more than one step in the ${field.name} field` };
    }
    let step = 1;
    if (stepText !== undefined) {
      if (!/^\d+$/.test(stepText) || Number(stepText) === 0) {
        return {
          error: `"${stepText}" is not a usable step in the ${field.name} field; steps are positive integers`,
        };
      }
      step = Number(stepText);
    }

    const stepMax = field.stepMax ?? field.max;
    let from: number;
    let to: number;
    if (base === "*" || (base === "?" && IS_DAY_FIELD(field))) {
      from = field.min;
      to = stepMax;
    } else if (base.includes("-")) {
      const rangeParts = base.split("-");
      if (rangeParts.length !== 2) {
        return {
          error: `"${base}" is not a valid range in the ${field.name} field (${rangeText(field)})`,
        };
      }
      const [startText = "", endText = ""] = rangeParts;
      const start = parseValue(startText, field);
      const end = parseValue(endText, field);
      if (start === undefined || end === undefined) {
        return {
          error: `"${base}" is not a valid range in the ${field.name} field (${rangeText(field)})`,
        };
      }
      if (start > end) {
        return {
          error:
            `"${base}" runs backwards in the ${field.name} field. ` +
            `To wrap past the end of the range, list both sides: "${start}-${stepMax},${field.min}-${end}"`,
        };
      }
      from = start;
      to = end;
    } else {
      const value = parseValue(base, field);
      if (value === undefined) {
        return { error: `"${base}" is not valid in the ${field.name} field (${rangeText(field)})` };
      }
      if (stepText === undefined) {
        from = value;
        to = value;
      } else {
        // "5/10" reads as "from 5 to the end of the range, every 10th".
        // For day-of-week, normalize Sunday alias 7 to 0 before stepping.
        from = value > stepMax ? field.min : value;
        to = stepMax;
      }
    }
    for (let value = from; value <= to; value += step) values.add(value);
  }
  return { values };
}

export function parseCronExpression(text: string): CronParseResult {
  const source = text.trim().replace(/\s+/g, " ");
  if (!source) return { ok: false, error: "The cron expression is empty." };

  const expansion = MACROS[source.toLowerCase()];
  if (expansion === undefined && source.startsWith("@")) {
    return {
      ok: false,
      error: `Unknown macro "${source}". Known macros: ${Object.keys(MACROS).join(", ")}.`,
    };
  }
  const parts = (expansion ?? source).split(" ");
  if (parts.length !== FIELDS.length) {
    const extra =
      parts.length === FIELDS.length + 1
        ? " Six fields read as a seconds-prefixed expression, which is not supported; drop the leading field."
        : "";
    return {
      ok: false,
      error:
        `A cron expression has ${FIELDS.length} fields (minute hour day-of-month month day-of-week), ` +
        `but "${source}" has ${parts.length}.${extra}`,
    };
  }

  const sets: Set<number>[] = [];
  for (const [index, field] of FIELDS.entries()) {
    const parsed = parseField(parts[index], field);
    if ("error" in parsed) return { ok: false, error: parsed.error };
    sets.push(parsed.values);
  }

  const [minutes, hours, daysOfMonth, months, daysOfWeek] = sets;
  if (daysOfWeek.delete(7)) daysOfWeek.add(0);

  const unrestricted = (part: string) =>
    part === "*" || part === "?" || part === "*/1" || part === "?/1";
  return {
    ok: true,
    spec: {
      source,
      minutes,
      hours,
      daysOfMonth,
      months,
      daysOfWeek,
      dayOfMonthRestricted: !unrestricted(parts[2]),
      dayOfWeekRestricted: !unrestricted(parts[4]),
    },
  };
}

/** True when the calendar day seen by `date` is selected by the expression. */
function selectsDay(spec: CronSpec, date: Date): boolean {
  const byDayOfMonth = spec.daysOfMonth.has(date.getDate());
  const byDayOfWeek = spec.daysOfWeek.has(date.getDay());
  // Both unrestricted: both sets are complete, so either rule below agrees.
  // One restricted: `&&` reduces to that field's answer.
  if (spec.dayOfMonthRestricted && spec.dayOfWeekRestricted) {
    return byDayOfMonth || byDayOfWeek;
  }
  return byDayOfMonth && byDayOfWeek;
}

/** A guard against expressions that never fire ("0 0 30 2 *"): ~500 years of hops. */
const MAX_HOPS = 20_000;

/**
 * The first minute strictly after `after` that the expression selects, as an
 * epoch millisecond value, or undefined when no such minute is found.
 *
 * Hours are advanced in real time rather than wall-clock arithmetic, so a DST
 * jump skips the hours that do not exist and repeats the ones that happen twice
 * — the same behaviour a reader of the local clock would expect.
 */
export function nextCronTime(spec: CronSpec, after: number): number | undefined {
  let cursor = Math.floor(after / 60_000) * 60_000 + 60_000;
  for (let hop = 0; hop < MAX_HOPS; hop++) {
    const date = new Date(cursor);
    if (!spec.months.has(date.getMonth() + 1)) {
      cursor = new Date(date.getFullYear(), date.getMonth() + 1, 1).getTime();
      continue;
    }
    if (!selectsDay(spec, date)) {
      cursor = new Date(date.getFullYear(), date.getMonth(), date.getDate() + 1).getTime();
      continue;
    }
    if (!spec.hours.has(date.getHours())) {
      cursor += (60 - date.getMinutes()) * 60_000;
      continue;
    }
    if (!spec.minutes.has(date.getMinutes())) {
      cursor += 60_000;
      continue;
    }
    return cursor;
  }
  return undefined;
}
