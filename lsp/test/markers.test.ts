// End-to-end tests of the language server. Each fixture is a Pyret program whose comments ask for LSP requests.
// A marker is a comment line under a line of code. Its carets mark a range of that line (`<-` marks the name the
// line starts with), and the words after them say what to do there:
//
//   #   ^^^^ @f                          call this range @f
//   #   ^ definition -> @f @g            textDocument/definition here answers exactly @f and @g
//   #   ^ rename newName=h -> @f @self   other request parameters are key=value
//   #   ^ rename newName=Num -> refused  the server answers with an error
//
// `@self` is the marker's own range, and `nothing` an empty answer.
import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import * as path from "node:path";
import {
  createProtocolConnection,
  Location,
  LocationLink,
  Range,
  StreamMessageReader,
  StreamMessageWriter,
  WorkspaceEdit,
} from "vscode-languageserver-protocol/node";

type Answer = { kind: "refused" } | { kind: "ranges"; ranges: string[] };

interface Request {
  method: string;
  params: Record<string, string>;
  expected: { kind: "refused" } | { kind: "ranges"; names: string[] };
}

interface Marker {
  range: Range;
  names: string[];
  request?: Request;
}

const nameChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_";

// Request parameters no marker should have to spell out.
const defaults: Record<string, object> = {
  references: { context: { includeDeclaration: true } },
};

function nameLength(code: string): number {
  let n = 0;
  while (n < code.length && nameChars.includes(code[n])) n++;
  return n;
}

function words(text: string): string[] {
  return text.split(" ").filter((w) => w !== "");
}

// The columns a comment line marks in `code` and the words after the mark, or undefined if it isn't a marker.
function mark(comment: string, code: string): { start: number; end: number; words: string[] } | undefined {
  if (comment.startsWith("# <-")) {
    return { start: 0, end: nameLength(code), words: words(comment.slice("# <-".length)) };
  }
  const start = comment.indexOf("^");
  if (!comment.startsWith("#") || start < 0 || comment.slice(1, start).trim() !== "") return undefined;
  let end = start;
  while (comment[end] === "^") end++;
  return { start, end, words: words(comment.slice(end)) };
}

function param(word: string): [string, string] {
  const eq = word.indexOf("=");
  return [word.slice(0, eq), word.slice(eq + 1)];
}

function request(ws: string[]): Request | undefined {
  const [method, ...rest] = ws;
  if (method === undefined) return undefined;
  const arrow = rest.indexOf("->");
  if (arrow < 0) throw new Error(`a ${method} marker without "->": ${ws.join(" ")}`);
  const answer = rest.slice(arrow + 1);
  return {
    method,
    params: Object.fromEntries(rest.slice(0, arrow).map(param)),
    expected: answer[0] === "refused"
      ? { kind: "refused" }
      : { kind: "ranges", names: answer.filter((w) => w !== "nothing") },
  };
}

function markers(text: string): Marker[] {
  const found: Marker[] = [];
  let code = { line: 0, text: "" };
  text.split("\n").forEach((line, n) => {
    const m = mark(line, code.text);
    if (m === undefined) {
      code = { line: n, text: line };
      return;
    }
    const firstRequestWord = m.words.findIndex((w) => !w.startsWith("@"));
    const names = firstRequestWord < 0 ? m.words : m.words.slice(0, firstRequestWord);
    found.push({
      range: Range.create(code.line, m.start, code.line, m.end),
      names,
      request: request(m.words.slice(names.length)),
    });
  });
  return found;
}

const show = (r: Range) => `${r.start.line}:${r.start.character}-${r.end.line}:${r.end.character}`;

// The ranges an answer names, each with its document's URI where that isn't the fixture's.
function answered(answer: unknown, uri: string): string[] {
  const at = (u: string, r: Range) => (u === uri ? show(r) : `${u} ${show(r)}`);
  if (answer === null || answer === undefined) return [];
  if (WorkspaceEdit.is(answer)) {
    return Object.entries(answer.changes ?? {}).flatMap(([u, edits]) => edits.map((e) => at(u, e.range)));
  }
  const items: unknown[] = Array.isArray(answer) ? answer : [answer];
  return items.map((item) => {
    if (LocationLink.is(item)) return at(item.targetUri, item.targetSelectionRange);
    if (Location.is(item)) return at(item.uri, item.range);
    return `not a location: ${JSON.stringify(item)}`;
  });
}

function expectedAnswer(m: Marker, request: Request, named: Map<string, Range>): Answer {
  if (request.expected.kind === "refused") return { kind: "refused" };
  const range = (n: string) => (n === "@self" ? m.range : named.get(n) ?? assert.fail(`no range is called ${n}`));
  return { kind: "ranges", ranges: request.expected.names.map((n) => show(range(n))).sort() };
}

const server = spawn(process.execPath, [path.join(__dirname, "..", "out", "server-node-tmp.js"), "--stdio"], {
  stdio: ["pipe", "pipe", "inherit"],
});
const connection = createProtocolConnection(
  new StreamMessageReader(server.stdout),
  new StreamMessageWriter(server.stdin),
);

before(async () => {
  connection.listen();
  await connection.sendRequest("initialize", { processId: process.pid, rootUri: null, capabilities: {} });
  await connection.sendNotification("initialized", {});
});

after(async () => {
  await connection.sendRequest("shutdown");
  await connection.sendNotification("exit");
  connection.dispose();
  server.kill();
});

const fixtures = path.join(__dirname, "..", "test", "fixtures");

for (const file of readdirSync(fixtures).filter((f) => f.endsWith(".arr"))) {
  const program = path.join(fixtures, file);
  const uri = "file://" + program;
  const text = readFileSync(program, "utf8");
  const found = markers(text);
  const named = new Map(found.flatMap((m) => m.names.map((n): [string, Range] => [n, m.range])));

  describe(file, () => {
    before(() =>
      connection.sendNotification("textDocument/didOpen", {
        textDocument: { uri, languageId: "pyret", version: 1, text },
      }));

    for (const m of found) {
      const req = m.request;
      if (req === undefined) continue;
      test(`line ${m.range.start.line + 1}, column ${m.range.start.character}: ${req.method}`, async () => {
        const params = { textDocument: { uri }, position: m.range.start, ...defaults[req.method], ...req.params };
        const got: Answer = await connection.sendRequest(`textDocument/${req.method}`, params).then(
          (answer) => ({ kind: "ranges", ranges: answered(answer, uri).sort() }),
          () => ({ kind: "refused" }),
        );
        assert.deepEqual(got, expectedAnswer(m, req, named));
      });
    }
  });
}
