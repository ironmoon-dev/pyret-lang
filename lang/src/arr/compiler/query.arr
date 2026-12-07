provide *

# NOTE: New LSP queries go here as functions that take the queried module's
# resolved names and the query parameters, then return results.

import either as E
import srcloc as S
import error-display as ED
import ast as A
import render-error-display as RED
import file("compile-structs.arr") as CS
import file("name-index.arr") as NI

type AtName<a> = { origin :: S.Srcloc, answer :: a }

fun at-name<a>(names :: Option<CS.NameResolution>, point :: S.Srcloc,
    answer :: (CS.NameResolution, NI.NameIndex, A.Name -> E.Either<String, a>)) -> E.Either<String, AtName<a>>:
  doc: "The answer about the name under the cursor, with the site of the name it was asked from."
  cases(Option) names:
    | none => E.left("Resolved AST not available")
    | some(named-result) =>
      index = named-result.name-index()
      cases(Option) index.site-at(point):
        | none => E.left("Did not select a name")
        | some(site) =>
          cases(E.Either) answer(named-result, index, site.atom):
            | left(reason) => E.left(reason)
            | right(found) => E.right({ origin: site.l, answer: found })
          end
      end
  end
end

fun jump-to-def(names :: Option<CS.NameResolution>, point :: S.Srcloc)
  -> E.Either<String, AtName<List<S.Srcloc>>>:
  doc: ```
       Every binding site of the name under the cursor: a contracted function's
       contract name and its own name. A name from another module, imported or
       included, has the one site where that module defines it.
       ```
  at-name(names, point, lam(named-result, index, atom):
    origin = origin-of(named-result.env, atom)
    defined = cases(Option) origin:
      | some(o) => definition-site(o)
      | none => none
    end
    imported = if origin.and-then(_.new-definition).or-else(true): none else: defined end
    cases(Option) first-some([list: imported, index.definitions.get(atom.key()), defined]):
      | some(locs) => E.right(locs)
      | none => E.left("No source location for " + atom.toname())
    end
  end)
end

fun first-some<a>(options :: List<Option<a>>) -> Option<a>:
  options.foldr(lam(o, rest): if is-some(o): o else: rest end end, none)
end

fun origin-of(env, atom :: A.Name) -> Option<CS.BindOrigin>:
  cases(Option) env.bindings.get-now(atom.key()):
    | some(vb) => some(vb.origin)
    | none => env.type-bindings.get-now(atom.key()).and-then(_.origin)
  end
end

fun definition-site(o :: CS.BindOrigin) -> Option<List<S.Srcloc>>:
  if S.is-srcloc(o.definition-bind-site): some([list: o.definition-bind-site]) else: none end
end

type HoverResult = { name :: String, docstring :: String, ann :: A.Ann }

fun hover(names :: Option<CS.NameResolution>, point :: S.Srcloc) -> E.Either<String, AtName<HoverResult>>:
  at-name(names, point, lam(named-result, _, atom):
    cases(Option) named-result.env.bindings.get-now(atom.key()):
      | none => E.left("No value identifier binding found")
      | some(vb) => E.right({ name: atom.toname(), docstring: vb.doc, ann: vb.ann })
    end
  end)
end

fun references(names :: Option<CS.NameResolution>, point :: S.Srcloc)
  -> E.Either<String, AtName<List<S.Srcloc>>>:
  at-name(names, point, lam(_, index, atom):
    E.right(index.sites-of(atom))
  end)
end

type Edit = { at :: S.Srcloc, old-text :: String, new-text :: String }

fun rename(names :: Option<CS.NameResolution>, point :: S.Srcloc, new-name :: Option<String>)
  -> E.Either<String, AtName<List<Edit>>>:
  doc: ```
       The edits renaming the name under the cursor: every site of it in this
       module, and every use of a checker derived from it (is-Shape, from
       Shape). A derived name is renamed through the name it comes from.
       Without a new name, the edits rename the name to itself, which checks
       that it can be renamed.
       ```
  at-name(names, point, lam(named-result, index, atom):
    name = atom.toname()
    to = new-name.or-else(name)
    if not(origin-of(named-result.env, atom).and-then(_.new-definition).or-else(false)):
      E.left(name + " is defined in another module")
    else:
      cases(Option) index.definitions.get(atom.key()):
        | none => E.left(name + " has no binding site in this module")
        | some(binders) =>
          if binders.all(lam(l): not(l.synthetic) end): renaming(named-result, index, atom, to)
          else if binders.all(_.synthetic):
            cases(Option) base-of(index, binders):
              | none => E.left(name + " is made by the compiler, not written in this module")
              | some(base) =>
                cases(Option) checked-name(to):
                  | none =>
                    E.left(name + " is derived from " + base.toname() + ", so its new name must be "
                        + A.make-checker-name("<name>"))
                  | some(base-to) => renaming(named-result, index, base, base-to)
                end
            end
          else: E.left(name + " is made by the compiler from another name")
          end
      end
    end
  end)
end

fun renaming(named-result :: CS.NameResolution, index :: NI.NameIndex, base :: A.Name, to :: String)
  -> E.Either<String, List<Edit>>:
  doc: ```
       The edits renaming base to `to`: its own sites, and the uses of the
       checkers derived from it. A variant is refused, as the cases branches
       that name it have no sites.
       ```
  derived = derived-keys(index, base)
  old = base.toname()
  if is-some(named-result.env.bindings.get-now(base.key())) and is-link(derived):
    E.left(old + " is a variant, and the cases branches that name it can't be renamed yet")
  else if is-field(named-result.ast, base):
    E.left(old + " is a field, and the uses that read it (." + old + ") have no sites to rename")
  else:
    checker-uses = for fold(uses from empty, k from derived): uses + index.written.get(k).or-else(empty) end
    own = for map(l from index.sites-of(base)): { at: l, old-text: old, new-text: to } end
    checkers = for map(l from checker-uses):
      { at: l, old-text: A.make-checker-name(old), new-text: A.make-checker-name(to) }
    end
    E.right(own + checkers)
  end
end

fun derived-keys(index :: NI.NameIndex, base :: A.Name) -> List<String>:
  doc: ```
       The keys of the names the compiler defines at a written binder of base:
       a data type's or a variant's checker, is-Shape or is-circle.
       ```
  marks = index.definitions.get-value(base.key()).map(_.as-synthetic())
  for filter(k from index.definitions.keys-list()):
    (k <> base.key()) and index.definitions.get-value(k).any(marks.member(_))
  end
end

fun is-field(ast :: A.Program, atom :: A.Name) -> Boolean block:
  doc: "Whether atom is a data variant's field, which is read by name (`.radius`) at no site."
  var found = false
  ast.visit(A.default-iter-visitor.{
    method s-variant-member(self, l, typ, bind) block:
      when A.is-s-bind(bind) and (bind.id == atom): found := true end
      true
    end
  })
  found
end

fun base-of(index :: NI.NameIndex, derived :: List<S.Srcloc>) -> Option<A.Name>:
  doc: "The name written where a derived name is defined: circle, for is-circle."
  sites = derived.map(index.site-at(_)).filter(is-some).map(_.value)
  sites.find(lam(s): derived.member(s.l.as-synthetic()) end).and-then(_.atom)
end

fun checked-name(checker :: String) -> Option<String>:
  doc: "The name whose checker is named `checker`, if there is one."
  prefix = string-length(A.make-checker-name(""))
  if string-length(checker) <= prefix: none
  else:
    name = string-substring(checker, prefix, string-length(checker))
    if A.make-checker-name(name) == checker: some(name) else: none end
  end
end

fun document-symbols(names :: Option<CS.NameResolution>)
  -> E.Either<String, List<{String; String; S.Srcloc}>>:
  cases(Option) names:
    | none => E.left("Resolved AST not available")
    | some(named-result) =>
      cases(CS.ComputedEnvironment) named-result.env:
        | computed-none => E.left("Computed environment not available")
        | computed-env(_, _, _, _, _, _, _) =>
          env = named-result.env

          value-symbols = for fold(acc from [list:], k from env.env.keys-list()):
            vb = env.env.get-value(k)
            loc = vb.origin.definition-bind-site
            if vb.origin.new-definition and S.is-srcloc(loc):
              kind = cases(CS.ValueBinder) vb.binder:
                | vb-letrec => "vb-letrec"
                | vb-let => "vb-let"
                | vb-var => "vb-var"
              end
              link({vb.origin.original-name.toname(); kind; loc}, acc)
            else:
              acc
            end
          end

          type-symbols = for fold(acc from [list:], k from env.type-env.keys-list()):
            tb = env.type-env.get-value(k)
            loc = tb.origin.definition-bind-site
            if tb.origin.new-definition and S.is-srcloc(loc):
              link({tb.origin.original-name.toname(); "type"; loc}, acc)
            else:
              acc
            end
          end

          E.right(value-symbols + type-symbols)
      end
  end
end

fun first-srcloc(ed :: ED.ErrorDisplay) -> Option<S.Srcloc>:
  doc: "Walk an ErrorDisplay tree and return the first concrete srcloc found."
  fun srcloc-opt(l):
    if S.is-srcloc(l): some(l) else: none end
  end
  fun first-in-list(eds):
    cases(List) eds:
      | empty => none
      | link(first, rest) =>
        cases(Option) first-srcloc(first):
          | some(l) => some(l)
          | none => first-in-list(rest)
        end
    end
  end
  cases(ED.ErrorDisplay) ed:
    | loc(l)                    => srcloc-opt(l)
    | cmcode(l)                 => srcloc-opt(l)
    | highlight(contents, locs, _) =>
      concrete = locs.filter(S.is-srcloc)
      if is-link(concrete): some(concrete.first)
      else: first-srcloc(contents)
      end
    | loc-display(l, _, contents) =>
      if S.is-srcloc(l): some(l) else: first-srcloc(contents) end
    | paragraph(contents)       => first-in-list(contents)
    | v-sequence(contents)      => first-in-list(contents)
    | bulleted-sequence(contents) => first-in-list(contents)
    | h-sequence(contents, _)   => first-in-list(contents)
    | h-sequence-sep(contents, _, _) => first-in-list(contents)
    | code(contents)            => first-srcloc(contents)
    | optional(contents)        => first-srcloc(contents)
    | text(_)                   => none
    | embed(_)                  => none
    | maybe-stack-loc(_, _, _, _) => none
  end
end

fun compile-error-loc(err :: CS.CompileError) -> Option<S.Srcloc>:
  doc: "Extract the primary source location directly from a CompileError variant's fields."
  fun srcloc-opt(l):
    if S.is-srcloc(l): some(l) else: none end
  end
  fun first-srcloc-in-list(locs):
    cases(List) locs.filter(S.is-srcloc):
      | empty => none
      | link(first, _) => some(first)
    end
  end
  cases(CS.CompileError) err:
    | wf-err(_, loc)                                      => srcloc-opt(loc)
    | wf-empty-block(loc)                                 => srcloc-opt(loc)
    | wf-err-split(_, locs)                               => first-srcloc-in-list(locs)
    | reserved-name(loc, _)                               => srcloc-opt(loc)
    | contract-on-import(loc, _, _, _)                    => srcloc-opt(loc)
    | contract-redefined(loc, _, _)                       => srcloc-opt(loc)
    | contract-non-function(loc, _, _, _)                 => srcloc-opt(loc)
    | contract-inconsistent-names(loc, _, _)              => srcloc-opt(loc)
    | contract-inconsistent-params(loc, _, _)             => srcloc-opt(loc)
    | contract-unused(loc, _)                             => srcloc-opt(loc)
    | contract-bad-loc(loc, _, _)                         => srcloc-opt(loc)
    | zero-fraction(loc, _)                               => srcloc-opt(loc)
    | mixed-binops(exp-loc, _, _, _, _)                   => srcloc-opt(exp-loc)
    | block-ending(l, _, _)                               => srcloc-opt(l)
    | single-branch-if(expr)                              => srcloc-opt(expr.l)
    | unwelcome-where(_, loc, _)                          => srcloc-opt(loc)
    | non-example(expr)                                   => srcloc-opt(expr.l)
    | tuple-get-bad-index(l, _, _, _)                     => srcloc-opt(l)
    | import-arity-mismatch(l, _, _, _, _)                => srcloc-opt(l)
    | no-arguments(expr)                                  => srcloc-opt(expr.l)
    | non-toplevel(_, l, _)                               => srcloc-opt(l)
    | unwelcome-test(loc)                                 => srcloc-opt(loc)
    | unwelcome-test-refinement(_, op)                    => srcloc-opt(op.l)
    | underscore-as(l, _)                                 => srcloc-opt(l)
    | underscore-as-pattern(l)                            => srcloc-opt(l)
    | underscore-as-expr(l)                               => srcloc-opt(l)
    | underscore-as-ann(l)                                => srcloc-opt(l)
    | block-needed(expr-loc, _)                           => srcloc-opt(expr-loc)
    | name-not-provided(name-loc, _, _, _)                => srcloc-opt(name-loc)
    | unbound-id(id)                                      => srcloc-opt(id.l)
    | unbound-var(_, loc)                                 => srcloc-opt(loc)
    | unbound-type-id(ann)                                => srcloc-opt(ann.l)
    | type-id-used-in-dot-lookup(loc, _)                  => srcloc-opt(loc)
    | type-id-used-as-value(id, _)                        => srcloc-opt(id.l)
    | unexpected-type-var(loc, _)                         => srcloc-opt(loc)
    | pointless-var(loc)                                  => srcloc-opt(loc)
    | pointless-rec(loc)                                  => srcloc-opt(loc)
    | pointless-shadow(loc)                               => srcloc-opt(loc)
    | bad-assignment(iuse, _)                             => srcloc-opt(iuse.l)
    | mixed-id-var(_, var-loc, _)                         => srcloc-opt(var-loc)
    | shadow-id(_, new-loc, _, _)                         => srcloc-opt(new-loc)
    | duplicate-id(_, new-loc, _)                         => srcloc-opt(new-loc)
    | duplicate-field(_, new-loc, _)                      => srcloc-opt(new-loc)
    | same-line(a, _, _)                                  => srcloc-opt(a)
    | template-same-line(a, _)                            => srcloc-opt(a)
    | type-mismatch(type-1, type-2)                       =>
        if type-1.l.before(type-2.l): srcloc-opt(type-1.l) else: srcloc-opt(type-2.l) end
    | incorrect-type(_, bad-loc, _, _)                    => srcloc-opt(bad-loc)
    | incorrect-type-expression(_, bad-loc, _, _, _)      => srcloc-opt(bad-loc)
    | bad-type-instantiation(app-type, _)                 => srcloc-opt(app-type.l)
    | incorrect-number-of-args(app-expr, _)               => srcloc-opt(app-expr.l)
    | method-missing-self(expr)                           => srcloc-opt(expr.l)
    | apply-non-function(app-expr, _)                     => srcloc-opt(app-expr.l)
    | tuple-too-small(_, _, _, _, access-loc)             => srcloc-opt(access-loc)
    | object-missing-field(_, _, _, access-loc)           => srcloc-opt(access-loc)
    | duplicate-variant(_, found, _)                      => srcloc-opt(found)
    | data-variant-duplicate-name(_, found, _)            => srcloc-opt(found)
    | duplicate-is-variant(_, _, base-found)              => srcloc-opt(base-found)
    | duplicate-is-data(_, _, base-found)                 => srcloc-opt(base-found)
    | duplicate-is-data-variant(_, _, base-found)         => srcloc-opt(base-found)
    | duplicate-branch(_, found, _)                       => srcloc-opt(found)
    | unnecessary-branch(branch, _, _)                    => srcloc-opt(branch.pat-loc)
    | unnecessary-else-branch(_, loc)                     => srcloc-opt(loc)
    | non-exhaustive-pattern(_, _, loc)                   => srcloc-opt(loc)
    | cant-match-on(_, _, loc)                            => srcloc-opt(loc)
    | different-branch-types(l, _)                        => srcloc-opt(l)
    | incorrect-number-of-bindings(branch, _)             => srcloc-opt(branch.pat-loc)
    | cases-singleton-mismatch(_, branch-loc, _)          => srcloc-opt(branch-loc)
    | given-parameters(_, loc)                            => srcloc-opt(loc)
    | unable-to-instantiate(loc)                          => srcloc-opt(loc)
    | unable-to-infer(loc)                                => srcloc-opt(loc)
    | unann-failed-test-inference(function-loc)           => srcloc-opt(function-loc)
    | toplevel-unann(arg)                                 => srcloc-opt(arg.l)
    | polymorphic-return-type-unann(function-loc)         => srcloc-opt(function-loc)
    | binop-type-error(binop, _, _, _, _)                 => srcloc-opt(binop.l)
    | cant-typecheck(_, loc)                              => srcloc-opt(loc)
    | unsupported(_, blame-loc)                           => srcloc-opt(blame-loc)
    | non-object-provide(loc)                             => srcloc-opt(loc)
    | no-module(loc, _)                                   => srcloc-opt(loc)
    | table-empty-header(loc)                             => srcloc-opt(loc)
    | table-empty-row(loc)                                => srcloc-opt(loc)
    | table-row-wrong-size(_, _, row)                     => srcloc-opt(row.l)
    | table-duplicate-column-name(column1, _)             => srcloc-opt(column1.l)
    | table-reducer-bad-column(ext, _)                    => srcloc-opt(ext.col.l)
    | table-sanitizer-bad-column(san-expr, _)             => srcloc-opt(san-expr.name.l)
    | load-table-bad-number-srcs(lte, _)                  => srcloc-opt(lte.l)
    | load-table-duplicate-sanitizer(_, _, dup)           => srcloc-opt(dup.l)
    | load-table-no-body(lte)                             => srcloc-opt(lte.l)
  end
end

fun get-diagnostics(loadables :: List<CS.Loadable>) -> List<{String; Option<S.Srcloc>}>:
  doc: "The loadables' compile errors as {message; maybe-loc} pairs."
  error-loadables = loadables.filter(lam(cr):
    CS.is-module-as-string(cr) and CS.is-err(cr.result-printer)
  end)
  for fold(diagnostics from empty, loadable from error-loadables):
    cases(CS.CompileResult) loadable.result-printer:
      | err(problems) =>
        for fold(acc from diagnostics, problem from problems):
          msg = RED.display-to-string(problem.render-reason(), tostring, empty)
          maybe-loc = compile-error-loc(problem)
          link({msg; maybe-loc}, acc)
        end
      | ok(_) => diagnostics
    end
  end
end
