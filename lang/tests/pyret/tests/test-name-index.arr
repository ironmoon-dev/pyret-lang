import ast as A
import srcloc as S
import lists as L
import file("../../../src/arr/compiler/name-index.arr") as NI
import file("../../../src/arr/compiler/compile-lib.arr") as CL
import file("../../../src/arr/compiler/compile-structs.arr") as CS
import file("../../../src/arr/compiler/cli-module-loader.arr") as CLI
import file("../test-compile-helper.arr") as C

# fun foo(x): print(x) end
# foo(1)
fun at(line, start-col, start-char, end-col, end-char):
  S.srcloc("t", line, start-col, start-char, line, end-col, end-char, false)
end
foo = A.s-atom("foo", 1)
x = A.s-atom("x", 2)
print-global = A.s-global("print")
foo-bind = at(1, 4, 4, 7, 7)
x-bind = at(1, 8, 8, 9, 9)
print-use = at(1, 12, 12, 17, 17)
x-use = at(1, 18, 18, 19, 19)
foo-use = at(2, 0, 25, 3, 28)
fun pt(line, col, char): S.srcloc("t", line, col, char, line, col, char, false) end
fun atom-at(index :: NI.NameIndex, point :: S.Srcloc) -> Option<A.Name>: index.site-at(point).and-then(_.atom) end
sites = [list:
  NI.binding-site(foo-bind, foo),
  NI.binding-site(x-bind, x),
  NI.use-site(print-use, print-global),
  NI.use-site(x-use, x),
  NI.use-site(foo-use, foo)]

check "a point finds the site holding it, its end included":
  index = NI.make-name-index(sites)
  atom-at(index, pt(1, 4, 4)) is some(foo)
  atom-at(index, pt(1, 7, 7)) is some(foo)
  atom-at(index, pt(1, 8, 8)) is some(x)
  atom-at(index, pt(1, 15, 15)) is some(print-global)
  atom-at(index, pt(1, 18, 18)) is some(x)
  atom-at(index, pt(2, 1, 26)) is some(foo)
end

check "a point outside every site finds nothing":
  index = NI.make-name-index(sites)
  atom-at(index, pt(1, 0, 0)) is none
  atom-at(index, pt(1, 10, 10)) is none
  atom-at(index, pt(1, 22, 22)) is none
  atom-at(index, pt(3, 0, 32)) is none
  atom-at(NI.empty-index, pt(1, 0, 0)) is none
end

check "definitions hold each atom's binding sites in source order, synthetic ones included":
  index = NI.make-name-index(sites)
  index.definitions.get(foo.key()) is some([list: foo-bind])
  index.definitions.get(x.key()) is some([list: x-bind])
  index.definitions.get(print-global.key()) is none
  contract-name = at(1, 0, 0, 3, 3)
  is-foo = A.s-atom("is-foo", 3)
  more = NI.make-name-index(sites + [list:
      NI.binding-site(contract-name, foo),
      NI.binding-site(foo-bind.as-synthetic(), is-foo)])
  more.definitions.get(foo.key()) is some([list: contract-name, foo-bind])
  more.definitions.get(is-foo.key()) is some([list: foo-bind.as-synthetic()])
  atom-at(more, pt(1, 5, 5)) is some(foo)
end

check "repeated sites count once; synthetic sites and sites without a srcloc stay out of the lookup":
  index = NI.make-name-index(sites + [list:
      NI.use-site(x-use, x),
      NI.use-site(x-use.as-synthetic(), foo),
      NI.use-site(S.builtin("generated"), foo)])
  index.sites-of(x) is [list: x-bind, x-use]
  index.sites-of(foo) is [list: foo-bind, foo-use]
end

check "overlapping written sites raise":
  NI.make-name-index([list: NI.use-site(at(1, 0, 0, 5, 5), foo), NI.use-site(at(1, 3, 3, 8, 8), x)])
    raises-satisfies NI.is-overlapping-sites
  NI.make-name-index([list: NI.use-site(at(1, 0, 0, 5, 5), foo), NI.use-site(at(1, 0, 0, 5, 5), x)])
    raises-satisfies NI.is-overlapping-sites
end

check "sites in different files at the same chars don't overlap":
  fun loc-in(file): S.srcloc(file, 1, 0, 0, 1, 5, 5, false) end
  index = NI.make-name-index([list: NI.use-site(loc-in("b"), x), NI.use-site(loc-in("a"), foo)])
  index.sites-of(foo) is [list: loc-in("a")]
  index.sites-of(x) is [list: loc-in("b")]
end

fun random-apart-sites() -> List<NI.NameSite>:
  doc: "Sites in source order, each starting at or after the previous one's end."
  for fold(acc from empty, i from range(0, 12)):
    start = cases(List) acc: | empty => 0 | link(last, _) => last.l.end-char end + num-random(3)
    stop = start + 1 + num-random(4)
    link(NI.use-site(at(1, start, start, stop, stop), A.s-atom("a", i)), acc)
  end.reverse()
end

check "site-at is the last site starting at or before the point, if it holds the point":
  num-random-seed(1307)
  wrong = for L.filter-map(i from range(0, 200)):
    given = random-apart-sites()
    index = NI.make-name-index(given.reverse())
    fun spec(p):
      holding = given.filter(lam(s): (s.l.start-char <= p) and (p <= s.l.end-char) end)
      cases(List) holding.reverse():
        | empty => none
        | link(s, _) => some(s)
      end
    end
    points = range(0, 70).filter(lam(p): index.site-at(pt(1, p, p)) <> spec(p) end)
    if is-empty(points): none else: some({given; points}) end
  end
  wrong is empty
end

fun resolved-index(lines :: List<String>) -> NI.NameIndex block:
  locator = C.string-to-named-locator(lines.join-str("\n"), "name-index-test")
  var resolved = none
  CL.compile-program(CL.compile-worklist(CLI.module-finder, locator, CLI.default-test-context),
    CS.default-compile-options.{
      collect-all: true,
      method on-compile(self, compiled, loadable, trace) block:
        when compiled.uri() == locator.uri():
          resolved := trace.find(lam(p): p.name == "Resolved names" end)
        end
        loadable
      end
    })
  resolved.value.result.name-index()
end

fun point-in(lines :: List<String>, line :: Number, col :: Number) -> S.Srcloc:
  offset = for fold(n from col, l from lines.take(line - 1)): n + string-length(l) + 1 end
  S.srcloc("t", line, col, offset, line, col, offset, false)
end

fun name-at(index :: NI.NameIndex, point :: S.Srcloc) -> Option<String>:
  atom-at(index, point).and-then(_.toname())
end

fun spans-of-name-at(index :: NI.NameIndex, point :: S.Srcloc) -> List<{Number; Number; Number}>:
  index.sites-of(atom-at(index, point).value)
    .map(lam(l): {l.start-line; l.start-column; l.end-column} end)
end

check "resolve-names records binders, uses, type names and a contract's name":
  prog = [list:
      "x :: Number",
      "x = 1",
      "fun f(y): y + x end",
      "f(x)"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 1, 0)) is some("x")
  name-at(index, point-in(prog, 1, 5)) is some("Number")
  name-at(index, point-in(prog, 2, 2)) is none
  name-at(index, point-in(prog, 3, 6)) is some("y")
  name-at(index, point-in(prog, 3, 10)) is some("y")
  name-at(index, point-in(prog, 3, 14)) is some("x")
  name-at(index, point-in(prog, 4, 0)) is some("f")
  spans-of-name-at(index, point-in(prog, 4, 2)) is [list: {1; 0; 1}, {2; 0; 1}, {3; 14; 15}, {4; 2; 3}]
end

check "a where block's names resolve once":
  prog = [list:
      "fun f(n):",
      "  n + 1",
      "where:",
      "  m = 2",
      "  f(m) is 3",
      "end"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 4, 2)) is some("m")
  name-at(index, point-in(prog, 5, 2)) is some("f")
  spans-of-name-at(index, point-in(prog, 5, 4)) is [list: {4; 2; 3}, {5; 4; 5}]
end

check "a check block's names resolve once":
  prog = [list:
      "check:",
      "  a = 1",
      "  a is 1",
      "end"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 2, 2)) is some("a")
  spans-of-name-at(index, point-in(prog, 3, 2)) is [list: {2; 2; 3}, {3; 2; 3}]
end

check "a refinement in a function's return annotation resolves once":
  prog = [list:
      "fun pos(n) -> Boolean: n > 0 end",
      "fun f(n) -> Number%(pos): n end"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 2, 20)) is some("pos")
end

check "provided names are uses":
  prog = [list:
      "provide { g: f } end",
      "provide-types { T :: T }",
      "type T = Number",
      "fun f(): 1 end"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 1, 13)) is some("f")
  name-at(index, point-in(prog, 2, 21)) is some("T")
  spans-of-name-at(index, point-in(prog, 2, 21)) is [list: {2; 21; 22}, {3; 5; 6}]
end

check "a variant's derived name is a use where written and synthetic where defined":
  prog = [list:
      "data Shape:",
      "  | circle(r)",
      "end",
      "is-circle(circle(1))"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 2, 4)) is some("circle")
  name-at(index, point-in(prog, 4, 0)) is some("is-circle")
  is-circle = atom-at(index, point-in(prog, 4, 0)).value
  index.sites-of(is-circle).map(lam(l): {l.start-line; l.start-column} end) is [list: {4; 0}]
  index.definitions.get-value(is-circle.key()).map(lam(l): {l.start-line; l.start-column; l.synthetic} end)
    is [list: {2; 4; true}]
end

check "names an include brings in have no written site":
  prog = [list:
      "include timing",
      "f = time-value"]
  index = resolved-index(prog)
  name-at(index, point-in(prog, 1, 2)) is none
  name-at(index, point-in(prog, 2, 4)) is some("time-value")
end
