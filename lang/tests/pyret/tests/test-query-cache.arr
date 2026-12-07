import filesystem as FS
import pathlib as P
import file("../../../src/arr/compiler/compile-lib.arr") as CL
import file("../../../src/arr/compiler/compile-structs.arr") as CS
import file("../../../src/arr/compiler/cli-module-loader.arr") as CLI
import file("../../../src/arr/compiler/query.arr") as Q
import srcloc as S

dir = FS.resolve("tests/compiled/query-cache")
when not(FS.exists(dir)):
  FS.create-dir(dir)
end
lib = FS.join(dir, "lib.arr")
main = FS.join(dir, "main.arr")

fun write(path :: String, lines :: List<String>):
  FS.write-file-string(path, lines.join-str("\n"))
end

fun query(cache) -> List<CL.ModuleResult>:
  options = CS.default-compile-options.{compiled-cache: "tests/compiled"}
  CLI.compile-for-query(options, CLI.query-worklist(options, main, cache), cache)
end

fun error-sites(cache) -> List<{String; Number}>:
  for map({_; loc} from Q.get-diagnostics(query(cache).map(_.loadable))):
    {P.basename(loc.value.source, ""); loc.value.start-line}
  end
end

fun definition-line(cache, line :: Number, col :: Number) -> Number:
  lines = string-split-all(FS.read-file-string(main), "\n")
  offset = for fold(n from col, l from lines.take(line - 1)): n + string-length(l) + 1 end
  point = S.srcloc(main, line, col, offset, line, col, offset, false)
  Q.jump-to-def(query(cache).last().names, point).v.answer.first.start-line
end

fun counting-puts<a>(store :: CL.Store<a>, counted :: (-> Nothing)) -> CL.Store<a>:
  store.{
    put: lam(uri, key, value) block:
      counted()
      store.put(uri, key, value)
    end
  }
end

fun compiled-and-parsed(cache) -> {Number; Number} block:
  var compiled = 0
  var parsed = 0
  query(cache.{
      results: counting-puts(cache.results, lam(): compiled := compiled + 1 end),
      parses: counting-puts(cache.parses, lam(): parsed := parsed + 1 end)
    })
  {compiled; parsed}
end

check "a query sees an edit to a module the program imports":
  cache = CLI.query-cache()
  write(lib, [list: "provide *", "fun double(n): n * 2 end"])
  write(main, [list: "include file(\"lib.arr\")", "x = double(2)"])
  error-sites(cache) is empty
  write(lib, [list: "provide *", "fun triple(n): n * 3 end"])
  error-sites(cache) is [list: {"main.arr"; 2}]
end

check "an included name's definition is where its module defines it":
  cache = CLI.query-cache()
  write(lib, [list: "provide *", "", "fun double(n): n * 2 end"])
  write(main, [list: "include file(\"lib.arr\")", "x = double(2)"])
  definition-line(cache, 2, 4) is 3
end

check "a query sees an edit to the program itself":
  cache = CLI.query-cache()
  write(main, [list: "fun f(): 1 end", "x = f()"])
  definition-line(cache, 2, 4) is 1
  write(main, [list: "", "", "fun f(): 1 end", "x = f()"])
  definition-line(cache, 4, 4) is 3
end

check "a query compiles only the modules whose inputs changed, and parses only those edited":
  cache = CLI.query-cache()
  write(lib, [list: "provide *", "fun double(n): n * 2 end"])
  write(main, [list: "include file(\"lib.arr\")", "x = double(2)"])
  query(cache)
  compiled-and-parsed(cache) is {0; 0}
  write(lib, [list: "provide *", "fun double(n): n + n end"])
  compiled-and-parsed(cache) is {1; 1}
  write(lib, [list: "provide *", "", "fun double(n): n + n end"])
  compiled-and-parsed(cache) is {2; 1}
end

check "a memory store holds only the newest value put for each uri":
  store = CL.memory-store()
  store.put("a", "1", "a1")
  store.put("b", "1", "b1")
  store.put("a", "2", "a2")
  store.get("a", "1") is none
  store.get("a", "2") is some("a2")
  store.get("b", "1") is some("b1")
  store.get("b", "2") is none
end
