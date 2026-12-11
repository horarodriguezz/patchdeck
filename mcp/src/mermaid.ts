/**
 * Checks Mermaid diagrams the way the app reads them: a port of the parsers
 * in `lib/diagrams/flowchart.dart` and `lib/diagrams/sequence.dart` (without
 * the layout). It reports the same problems the app shows under the drawing,
 * so Claude can fix them before the user sees them.
 */

export type DiagramKind = 'flowchart' | 'sequence' | 'unknown';

export interface DiagramIssue {
  line: number;
  message: string;
}

export interface DiagramCheck {
  kind: DiagramKind;
  issues: DiagramIssue[];
  /** What was understood, e.g. `{ nodes: 5, edges: 4, subgraphs: 1 }`. */
  summary: Record<string, number>;
}

/** Lines with front matter and `%%` comments removed: [line number, text]. */
function sourceLines(source: string): [number, string][] {
  const lines = source.replace(/\r\n/g, '\n').split('\n');
  const out: [number, string][] = [];
  let i = 0;
  while (i < lines.length && !lines[i]!.trim()) i++;
  if (i < lines.length && lines[i]!.trim() === '---') {
    const close = lines.findIndex((l, k) => k > i && l.trim() === '---');
    if (close > 0) i = close + 1;
  }
  for (; i < lines.length; i++) {
    const t = stripComment(lines[i]!).trim();
    if (t) out.push([i + 1, t]);
  }
  return out;
}

function stripComment(line: string): string {
  let quote = false;
  for (let i = 0; i < line.length - 1; i++) {
    if (line[i] === '"') quote = !quote;
    if (!quote && line[i] === '%' && line[i + 1] === '%') return line.slice(0, i);
  }
  return line;
}

/** Same rule as `diagramKindOf` in `lib/models/diagram.dart`. */
export function diagramKindOf(source: string): DiagramKind {
  let front = false;
  for (const raw of source.split('\n')) {
    const line = raw.trim();
    if (line === '---') {
      front = !front;
      continue;
    }
    if (front || !line || line.startsWith('%%')) continue;
    const word = line.split(/[\s;]/)[0];
    if (word === 'flowchart' || word === 'graph') return 'flowchart';
    if (word === 'sequenceDiagram') return 'sequence';
    return 'unknown';
  }
  return 'unknown';
}

export function checkDiagram(source: string): DiagramCheck {
  const kind = diagramKindOf(source);
  if (kind === 'flowchart') return checkFlowchart(source);
  if (kind === 'sequence') return checkSequence(source);
  return {
    kind,
    issues: [
      {
        line: 1,
        message: source.trim()
          ? 'La primera línea debe ser "flowchart TD" (o graph LR, …) o "sequenceDiagram"'
          : 'El diagrama está vacío',
      },
    ],
    summary: {},
  };
}

// ----------------------------------------------------------------- flowchart

const idStart = /^[\p{L}\p{N}_$]/u;
const isIdChar = /^[\p{L}\p{N}_$]/u;

const shapes: [string, string][] = [
  ['(((', ')))'],
  ['((', '))'],
  ['([', '])'],
  ['[[', ']]'],
  ['[(', ')]'],
  ['{{', '}}'],
  ['[/', '/]'],
  ['[\\', '\\]'],
  ['[', ']'],
  ['(', ')'],
  ['{', '}'],
  ['>', ']'],
];

const linkRe = /^(<|x(?=[-=.])|o(?=[-=.]))?(-{2,}|={2,}|-\.+-|~{3,})(>|x(?![\p{L}\p{N}_])|o(?![\p{L}\p{N}_]))?/u;
const textLinkCloseRe = /(-{2,}|={2,}|\.+-)(>|x|o)?/g;

function splitStatements(line: string): string[] {
  const out: string[] = [];
  let depth = 0;
  let quote = false;
  let start = 0;
  for (let i = 0; i < line.length; i++) {
    const c = line[i]!;
    if (c === '"') quote = !quote;
    if (quote) continue;
    if ('[({'.includes(c)) depth++;
    if (')]}'.includes(c) && depth > 0) depth--;
    if (c === ';' && depth === 0) {
      out.push(line.slice(start, i));
      start = i + 1;
    }
  }
  out.push(line.slice(start));
  return out;
}

class Cursor {
  i = 0;
  constructor(readonly s: string) {}
  get done(): boolean {
    return this.i >= this.s.length;
  }
  get rest(): string {
    return this.s.slice(this.i);
  }
  skipWs(): void {
    while (this.i < this.s.length && (this.s[this.i] === ' ' || this.s[this.i] === '\t')) this.i++;
  }
}

const ellipsis = (s: string, n = 30) => (s.length > n ? `${s.slice(0, n)}…` : s);

function parseNode(c: Cursor, nodes: Set<string>): string | null {
  if (c.done || !idStart.test(c.s[c.i]!)) return null;
  const start = c.i;
  while (!c.done) {
    const ch = c.s[c.i]!;
    const next = c.s[c.i + 1];
    if (isIdChar.test(ch)) {
      c.i++;
    } else if (
      (ch === '-' || ch === '.') &&
      next !== undefined &&
      isIdChar.test(next) &&
      !(ch === '-' && 'ox'.includes(next) && c.i + 2 < c.s.length && !isIdChar.test(c.s[c.i + 2]!))
    ) {
      c.i++;
    } else {
      break;
    }
  }
  const id = c.s.slice(start, c.i);
  nodes.add(id);
  for (const [open, close] of shapes) {
    if (!c.s.startsWith(open, c.i)) continue;
    let j = c.i + open.length;
    if (c.s.slice(j).trimStart().startsWith('"')) {
      const q0 = c.s.indexOf('"', j);
      const q1 = c.s.indexOf('"', q0 + 1);
      if (q1 < 0) return null;
      j = q1 + 1;
      while (j < c.s.length && c.s[j] === ' ') j++;
      if (c.s.startsWith(close, j)) {
        c.i = j + close.length;
        break;
      }
      const alt = close === '/]' ? '\\]' : close === '\\]' ? '/]' : null;
      if (alt === null || !c.s.startsWith(alt, j)) return null;
      c.i = j + alt.length;
      break;
    }
    let end = c.s.indexOf(close, j);
    if (close === '/]' || close === '\\]') {
      const altEnd = c.s.indexOf(close === '/]' ? '\\]' : '/]', j);
      if (altEnd >= 0 && (end < 0 || altEnd < end)) end = altEnd;
    }
    if (end < 0) return null;
    c.i = end + close.length;
    break;
  }
  if (c.s.startsWith('@{', c.i)) {
    const end = c.s.indexOf('}', c.i);
    c.i = end < 0 ? c.s.length : end + 1;
  }
  if (c.s.startsWith(':::', c.i)) {
    c.i += 3;
    while (!c.done && /[\w-]/.test(c.s[c.i]!)) c.i++;
  }
  return id;
}

function parseLink(c: Cursor): boolean {
  const m = linkRe.exec(c.rest);
  if (!m) return false;
  const body = m[2]!;
  const head = m[3];
  c.i += m[0].length;
  if (!head && (body === '--' || body === '==' || body === '-.') && c.s[c.i] === ' ') {
    textLinkCloseRe.lastIndex = c.i;
    let cm: RegExpExecArray | null;
    while ((cm = textLinkCloseRe.exec(c.s))) {
      if (cm.index > c.i && c.s[cm.index - 1] === ' ') {
        c.i = cm.index + cm[0].length;
        break;
      }
    }
  }
  c.skipWs();
  if (c.s[c.i] === '|') {
    const end = c.s.indexOf('|', c.i + 1);
    if (end < 0) return false;
    c.i = end + 1;
  }
  return true;
}

/** Returns an error message, or null; counts edges in [counts]. */
function parseChain(s: string, nodes: Set<string>, counts: { edges: number }): string | null {
  const c = new Cursor(s);
  let prev = 0;
  for (;;) {
    let group = 0;
    for (;;) {
      c.skipWs();
      const id = parseNode(c, nodes);
      if (id === null) return c.done ? 'Falta un nodo al final' : `No entiendo "${ellipsis(c.rest)}"`;
      group++;
      c.skipWs();
      if (c.s[c.i] === '&') {
        c.i++;
        continue;
      }
      break;
    }
    counts.edges += prev * group;
    c.skipWs();
    if (c.done) return null;
    if (!parseLink(c)) return `No entiendo "${ellipsis(c.rest)}"`;
    prev = group;
  }
}

function checkFlowchart(source: string): DiagramCheck {
  const issues: DiagramIssue[] = [];
  const nodes = new Set<string>();
  const counts = { edges: 0 };
  let depth = 0;
  let subgraphs = 0;
  let header = false;
  const lines = sourceLines(source);
  for (const [lineNo, line] of lines) {
    for (const stmt of splitStatements(line)) {
      const s = stmt.trim();
      if (!s) continue;
      const word = s.split(/\s+/)[0]!;
      if (!header) {
        header = true;
        if (word === 'flowchart' || word === 'graph') continue;
        issues.push({ line: lineNo, message: 'Se esperaba "flowchart TD" (o graph LR, …) al comienzo' });
      }
      switch (word) {
        case 'subgraph':
          depth++;
          subgraphs++;
          continue;
        case 'end':
          if (depth === 0) issues.push({ line: lineNo, message: '"end" sin subgraph' });
          else depth--;
          continue;
        case 'direction':
        case 'classDef':
        case 'class':
        case 'style':
        case 'linkStyle':
        case 'click':
        case 'accTitle':
        case 'accDescr':
        case 'accTitle:':
        case 'accDescr:':
          continue;
      }
      const err = parseChain(s, nodes, counts);
      if (err) issues.push({ line: lineNo, message: err });
    }
  }
  if (!header) issues.push({ line: 1, message: 'El diagrama está vacío' });
  if (depth > 0) issues.push({ line: lines[lines.length - 1]?.[0] ?? 1, message: 'Falta "end" de un subgraph' });
  return { kind: 'flowchart', issues, summary: { nodes: nodes.size, edges: counts.edges, subgraphs } };
}

// ------------------------------------------------------------------ sequence

const blockKinds = new Set(['loop', 'alt', 'opt', 'par', 'critical', 'break', 'rect']);
const elseKinds = new Set(['else', 'and', 'option']);
const participantRe = /^(?:create\s+)?(participant|actor)\s+(.+?)(?:\s+as\s+(.+))?$/;
const messageRe = /^(.+?)\s*(<<-->>|<<->>|-->>|->>|-->|->|--x|-x|--\)|-\))\s*([+-]?)\s*(.+?)\s*:(.*)$/;
const noteRe = /^note\s+(left of|right of|over)\s+([^:]+?)\s*:(.*)$/i;

function checkSequence(source: string): DiagramCheck {
  const issues: DiagramIssue[] = [];
  const participants = new Set<string>();
  let messages = 0;
  let notes = 0;
  let blocks = 0;
  let depth = 0;
  let boxes = 0;
  let header = false;
  const lines = sourceLines(source);
  for (const [lineNo, raw] of lines) {
    const s = raw.endsWith(';') ? raw.slice(0, -1).trim() : raw;
    if (!header) {
      header = true;
      if (s.split(/\s+/)[0] === 'sequenceDiagram') continue;
      issues.push({ line: lineNo, message: 'Se esperaba "sequenceDiagram" al comienzo' });
    }
    const word = s.split(/\s+/)[0]!;
    const rest = s.slice(word.length).trim();
    if (['autonumber', 'title', 'title:', 'destroy', 'links', 'link', 'properties', 'details'].includes(word)) continue;
    if (word === 'box') {
      boxes++;
      continue;
    }
    if (word === 'activate' || word === 'deactivate') {
      if (!rest) issues.push({ line: lineNo, message: 'Falta el participante' });
      else participants.add(rest);
      continue;
    }
    if (word === 'end') {
      if (depth > 0) depth--;
      else if (boxes > 0) boxes--;
      else issues.push({ line: lineNo, message: '"end" sin bloque abierto' });
      continue;
    }
    if (blockKinds.has(word)) {
      depth++;
      blocks++;
      continue;
    }
    if (elseKinds.has(word)) {
      if (depth === 0) issues.push({ line: lineNo, message: `"${word}" fuera de un bloque` });
      continue;
    }
    const pm = participantRe.exec(s);
    if (pm) {
      participants.add(pm[2]!.trim());
      continue;
    }
    const nm = noteRe.exec(s);
    if (nm) {
      for (const a of nm[2]!.split(',')) if (a.trim()) participants.add(a.trim());
      notes++;
      continue;
    }
    const mm = messageRe.exec(s);
    if (mm) {
      participants.add(mm[1]!.trim());
      participants.add(mm[4]!.trim());
      messages++;
      continue;
    }
    issues.push({ line: lineNo, message: `No entiendo "${ellipsis(s, 40)}"` });
  }
  if (!header) issues.push({ line: 1, message: 'El diagrama está vacío' });
  if (depth > 0) issues.push({ line: lines[lines.length - 1]?.[0] ?? 1, message: 'Falta "end" de un bloque' });
  return { kind: 'sequence', issues, summary: { participants: participants.size, messages, notes, blocks } };
}
