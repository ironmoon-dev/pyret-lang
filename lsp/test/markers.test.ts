// End-to-end tests of the language server. Each fixture is a Pyret program whose comments ask for LSP requests.
// A marker is a comment line under a line of code. Its carets mark a range of that line, and `<-` the name the
// line starts with. A marker either names its range or sends a request from it:
//
//   #   ^^^^ @f                          call this range @f
//   #   ^ definition -> @f @g            textDocument/definition here answers exactly @f and @g
//   #   ^ rename newName=h -> @f @self   other request parameters are key=value
//   #   ^ rename newName=Num -> refused  the server answers with an error
//   #   ^ rename newName=is-h -> @f=h    an edit that writes other text than newName shows it
//   #   ^ origin -> @f                   the range of the name textDocument/definition was asked from
//
// `@self` is the marker's own range, and `nothing` an empty answer.
import { after, before, describe, test } from "node:test";
import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { readdirSync, readFileSync } from "node:fs";
import * as path from "node:path";
import {
  createProtocolConnection,
  Diagnostic,
  Location,
  LocationLink,
  LSPErrorCodes,
  Range,
  StreamMessageReader,
  StreamMessageWriter,
  WorkspaceEdit,
} from "vscode-languageserver-protocol/node";

const serverScript = path.join(__dirname, "..", "out", "server-node-tmp.js");
const fixtures = path.join(__dirname, "..", "test", "fixtures");

type Answer = { kind: "refused" } | { kind: "ranges"; ranges: string[] };
type Expected = { kind: "refused" } | { kind: "ranges"; names: string[] };

type Request = { kind: "request"; range: Range; method: string; params: Record<string, string>; expected: Expected };
type Marker = { kind: "name"; range: Range; name: string } | Request;

// Request parameters no marker should have to spell out.
const defaults: Record<string, object> = {
  references: { context: { includeDeclaration: true } },
};

// Markers that send another request and read a different part of its answer.
const views: Record<string, { method: string; read: (answer: unknown) => unknown }> = {
  origin: {
    method: "definition",
    read: (answer) => (answer as LocationLink[] | null)?.map((l) => l.originSelectionRange),
  },
};

// The range a comment line marks in the code line above it, and the text after the mark.
function markOf(comment: string, line: number, code: string): { range: Range; text: string } | undefined {
  const arrow = /^# <-(.*)$/.exec(comment);
  if (arrow) {
    const name = /^[\w-]*/.exec(code)?.[0] ?? "";
    return { range: Range.create(line, 0, line, name.length), text: arrow[1] };
  }
  const carets = /^#( *)(\^+)(.*)$/.exec(comment);
  if (!carets) return undefined;
  const start = 1 + carets[1].length;
  return { range: Range.create(line, start, line, start + carets[2].length), text: carets[3] };
}

function parseMarker(range: Range, text: string): Marker {
  const [first, ...rest] = text.trim().split(/\s+/);
  if (first.startsWith("@")) return { kind: "name", range, name: first };
  const arrow = rest.indexOf("->");
  if (arrow < 0) throw new Error(`a marker without "->": ${text}`);
  const answer = rest.slice(arrow + 1);
  return {
    kind: "request",
    range,
    method: first,
    params: Object.fromEntries(rest.slice(0, arrow).map((p) => p.split("="))),
    expected: answer[0] === "refused"
      ? { kind: "refused" }
      : { kind: "ranges", names: answer.filter((w) => w !== "nothing") },
  };
}

function markers(text: string): Marker[] {
  const found: Marker[] = [];
  let code = { line: 0, text: "" };
  for (const [n, line] of text.split("\n").entries()) {
    const mark = markOf(line, code.line, code.text);
    if (mark) found.push(parseMarker(mark.range, mark.text));
    else code = { line: n, text: line };
  }
  return found;
}

const show = (r: Range) => `${r.start.line}:${r.start.character}-${r.end.line}:${r.end.character}`;

// The ranges an answer names, each with its document's URI where that isn't the fixture's, and each edit's text where that
// isn't the new name.
function answered(answer: unknown, uri: string, newName?: string): string[] {
  const at = (u: string, r: Range) => (u === uri ? show(r) : `${u} ${show(r)}`);
  if (answer === null || answer === undefined) return [];
  if (typeof answer === "object" && "items" in answer && Array.isArray(answer.items)) {
    return (answer.items as Diagnostic[]).map((d) => show(d.range));
  }
  if (WorkspaceEdit.is(answer)) {
    const text = (t: string) => (t === newName ? "" : `=${t}`);
    return Object.entries(answer.changes ?? {}).flatMap(([u, edits]) => edits.map((e) => at(u, e.range) + text(e.newText)));
  }
  const items: unknown[] = Array.isArray(answer) ? answer : [answer];
  return items.map((item) => {
    if (LocationLink.is(item)) return at(item.targetUri, item.targetSelectionRange);
    if (Location.is(item)) return at(item.uri, item.range);
    if (Range.is(item)) return show(item);
    return `not a location: ${JSON.stringify(item)}`;
  });
}

// A refusal is the server declining the request; any other error, such as an unknown method or a crash, is shown.
function refusal(error: { code: number; message: string }): Answer {
  return error.code === LSPErrorCodes.RequestFailed
    ? { kind: "refused" }
    : { kind: "ranges", ranges: [`error ${error.code}: ${error.message}`] };
}

function expectedAnswer(request: Request, named: Map<string, Range>): Answer {
  if (request.expected.kind === "refused") return request.expected;
  const range = (n: string) => (n === "@self" ? request.range : named.get(n) ?? assert.fail(`no range is called ${n}`));
  const shown = (n: string) => {
    const [name, text] = n.split("=");
    return show(range(name)) + (text === undefined ? "" : `=${text}`);
  };
  return { kind: "ranges", ranges: request.expected.names.map(shown).sort() };
}

const server = spawn(process.execPath, [serverScript, "--stdio"], { stdio: ["pipe", "pipe", "inherit"] });
const connection = createProtocolConnection(
  new StreamMessageReader(server.stdout),
  new StreamMessageWriter(server.stdin),
);

before(async () => {
  connection.listen();
  const capabilities = { textDocument: { definition: { linkSupport: true }, rename: { prepareSupport: true } } };
  await connection.sendRequest("initialize", { processId: process.pid, rootUri: null, capabilities });
  await connection.sendNotification("initialized", {});
});

after(async () => {
  await connection.sendRequest("shutdown");
  await connection.sendNotification("exit");
  connection.dispose();
  server.kill();
});

for (const file of readdirSync(fixtures).filter((f) => f.endsWith(".arr"))) {
  const program = path.join(fixtures, file);
  const uri = "file://" + program;
  const text = readFileSync(program, "utf8");
  const found = markers(text);
  const named = new Map<string, Range>();
  for (const m of found) if (m.kind === "name") named.set(m.name, m.range);

  describe(file, () => {
    before(() =>
      connection.sendNotification("textDocument/didOpen", {
        textDocument: { uri, languageId: "pyret", version: 1, text },
      }));

    for (const m of found) {
      if (m.kind !== "request") continue;
      test(`line ${m.range.start.line + 1}, column ${m.range.start.character}: ${m.method}`, async () => {
        const view = views[m.method] ?? { method: m.method, read: (answer: unknown) => answer };
        const params = { textDocument: { uri }, position: m.range.start, ...defaults[view.method], ...m.params };
        const got: Answer = await connection.sendRequest(`textDocument/${view.method}`, params).then(
          (answer) => ({ kind: "ranges", ranges: answered(view.read(answer), uri, m.params.newName).sort() }),
          (error) => refusal(error),
        );
        assert.deepEqual(got, expectedAnswer(m, named));
      });
    }
  });
}

// The server compiles the file on disk, so a rename found there could miss a use that is only in the editor.
test("a rename is refused while the document has unsaved changes", async () => {
  const program = path.join(fixtures, "shadow.arr");
  const uri = "file://" + program;
  const text = readFileSync(program, "utf8") + "x + 1\n";
  await connection.sendNotification("textDocument/didChange", { textDocument: { uri, version: 2 }, contentChanges: [{ text }] });
  const rename = { textDocument: { uri }, position: { line: 0, character: 0 }, newName: "z" };
  const refused = (error: unknown) => refusal(error as { code: number; message: string }).kind === "refused";
  await assert.rejects(connection.sendRequest("textDocument/rename", rename), refused);
});
