import filesystem as FS
import pathlib as P
import file("../../../src/arr/compiler/compile-lib.arr") as CL
import file("../../../src/arr/compiler/compile-structs.arr") as CS
import file("../../../src/arr/compiler/cli-module-loader.arr") as CLI
import file("../../../src/arr/compiler/query.arr") as Q

dir = FS.resolve("tests/compiled/query-cache")
when not(FS.exists(dir)):
  FS.create-dir(dir)
end
lib = FS.join(dir, "lib.arr")
main = FS.join(dir, "main.arr")

fun write(path :: String, lines :: List<String>):
  FS.write-file-string(path, lines.join-str("\n"))
end

fun query(store :: CL.Store<CL.ModuleResult>) -> List<CL.ModuleResult>:
  options = CS.default-compile-options.{compiled-cache: "tests/compiled"}
  CLI.compile-for-query(options, CLI.query-worklist(options, main), store)
end

fun error-sites(store :: CL.Store<CL.ModuleResult>) -> List<{String; Number}>:
  for map({_; loc} from Q.get-diagnostics(query(store).map(_.loadable))):
    {P.basename(loc.value.source, ""); loc.value.start-line}
  end
end

fun definition-line(store :: CL.Store<CL.ModuleResult>, line :: Number, col :: Number) -> Number:
  Q.jump-to-def(query(store).last().names, line, col).v.first.start-line
end

fun compiled-by(store :: CL.Store<CL.ModuleResult>) -> Number block:
  var compiled = 0
  query(store.{ put: lam(uri, key, result) block:
        compiled := compiled + 1
        store.put(uri, key, result)
      end })
  compiled
end

check "a query sees an edit to a module the program imports":
  store = CL.memory-store()
  write(lib, [list: "provide *", "fun double(n): n * 2 end"])
  write(main, [list: "include file(\"lib.arr\")", "x = double(2)"])
  error-sites(store) is empty
  write(lib, [list: "provide *", "fun triple(n): n * 3 end"])
  error-sites(store) is [list: {"main.arr"; 2}]
end

check "a query sees an edit to the program itself":
  store = CL.memory-store()
  write(main, [list: "fun f(): 1 end", "x = f()"])
  definition-line(store, 2, 4) is 1
  write(main, [list: "", "", "fun f(): 1 end", "x = f()"])
  definition-line(store, 4, 4) is 3
end

check "a query compiles only the modules whose inputs changed":
  store = CL.memory-store()
  write(lib, [list: "provide *", "fun double(n): n * 2 end"])
  write(main, [list: "include file(\"lib.arr\")", "x = double(2)"])
  query(store)
  compiled-by(store) is 0
  write(lib, [list: "provide *", "fun double(n): n + n end"])
  compiled-by(store) is 1
  write(lib, [list: "provide *", "", "fun double(n): n + n end"])
  compiled-by(store) is 2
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
