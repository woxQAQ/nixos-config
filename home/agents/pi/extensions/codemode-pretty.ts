import type { ExtensionAPI, Theme } from "@earendil-works/pi-coding-agent";

const JSON_TOKEN = /"(?:[^"\\]|\\.)*"|[^\s{}\[\],:]+|[{}\[\],:]/g;

/** Format and highlight valid JSON without rewriting numeric literals, duplicate keys, or escapes. */
function prettyJson(input: string, theme: Theme): string | undefined {
  const source = input.trim();
  if (!source.startsWith("{") && !source.startsWith("[")) return undefined;
  try {
    JSON.parse(source);
  } catch {
    // Plain text and truncated JSON remain readable in their original form.
    return undefined;
  }

  const tokens = source.match(JSON_TOKEN);
  if (!tokens) return undefined;
  const parts: string[] = [];
  let depth = 0;
  const newline = () => parts.push(`\n${"  ".repeat(depth)}`);

  for (let index = 0; index < tokens.length; index++) {
    const token = tokens[index];
    switch (token) {
      case "{":
      case "[":
        parts.push(theme.fg("syntaxPunctuation", token));
        depth++;
        if (tokens[index + 1] !== "}" && tokens[index + 1] !== "]") newline();
        break;
      case "}":
      case "]":
        depth--;
        if (tokens[index - 1] !== "{" && tokens[index - 1] !== "[") newline();
        parts.push(theme.fg("syntaxPunctuation", token));
        break;
      case ",":
        parts.push(theme.fg("syntaxPunctuation", token));
        newline();
        break;
      case ":":
        parts.push(`${theme.fg("syntaxPunctuation", ":")} `);
        break;
      default:
        if (token.startsWith('"')) {
          const isKey = tokens[index + 1] === ":";
          parts.push(theme.fg(isKey ? "syntaxVariable" : "syntaxString", token));
        } else if (token === "true" || token === "false" || token === "null") {
          parts.push(theme.fg("syntaxKeyword", token));
        } else {
          parts.push(theme.fg("syntaxNumber", token));
        }
    }
  }
  return parts.join("");
}

function prettyJsonText(text: string, theme: Theme): string {
  const whole = prettyJson(text, theme);
  if (whole !== undefined) return whole;
  return text
    .split("\n")
    .map((line) => prettyJson(line, theme) ?? line)
    .join("\n");
}

export default function (pi: ExtensionAPI) {
  pi.registerToolRenderer((toolName, next) => {
    const original = next();
    if (toolName !== "codemode" || !original?.renderResult) return original;
    const renderResult = original.renderResult;

    return {
      ...original,
      renderResult(result, options, theme, context) {
        if (options.isPartial) return renderResult(result, options, theme, context);
        // Format a presentation-only copy; transcript and model-facing content stay intact.
        const content = result.content.map((block) =>
          block.type === "text" ? { ...block, text: prettyJsonText(block.text, theme) } : block,
        );
        return renderResult({ ...result, content }, options, theme, context);
      },
    };
  });
}
