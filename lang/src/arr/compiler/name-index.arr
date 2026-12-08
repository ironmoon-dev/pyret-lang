provide *
provide-types *

import ast as A
import srcloc as S
import string-dict as SD

data NameSite:
  | binding-site(l :: A.Loc, atom :: A.Name)
  | use-site(l :: A.Loc, atom :: A.Name)
end

data NameIndex:
  | name-index(
      sites :: RawArray<NameSite>,
      written :: SD.StringDict<List<A.Loc>>,
      definitions :: SD.StringDict<List<A.Loc>>)
sharing:
  method site-at(self, point :: S.Srcloc) -> Option<NameSite>:
    doc: ```
         The site holding point, its end included, as a cursor
         just after a name is on it; where one site ends and the next starts,
         the next. It compares positions only, so it answers for an index
         of one file.
         ```
    fun last-starting-by(lo, hi):
      if lo >= hi: lo - 1
      else:
        mid = num-floor((lo + hi) / 2)
        if point.before(raw-array-get(self.sites, mid).l): last-starting-by(lo, mid)
        else: last-starting-by(mid + 1, hi)
        end
      end
    end
    i = last-starting-by(0, raw-array-length(self.sites))
    if i < 0: none
    else:
      site = raw-array-get(self.sites, i)
      if site.l.contains(point): some(site) else: none end
    end
  end,
  method sites-of(self, atom :: A.Name) -> List<A.Loc>:
    doc: "The locs of the atom's written sites, in source order."
    self.written.get(atom.key()).or-else(empty)
  end
end

fun make-name-index(sites :: List<NameSite>) -> NameIndex:
  doc: ```
       The lookup holds each site at a written srcloc once, by file and in
       source order within it (a program spliced from others has several),
       and raises if two in one file overlap. Definitions hold the locs of
       every binding site at a srcloc, synthetic ones included.
       ```
  located = in-source-order(sites.filter(lam(s): S.is-srcloc(s.l) end))
  lookup = for fold(acc from empty, s from located.filter(lam(s): not(s.l.synthetic) end)):
    cases(List) acc:
      | empty => [list: s]
      | link(last, _) =>
        if same-site(last, s): acc
        else if loc-before(s.l, last.l.at-end()): raise(overlapping-sites(last, s))
        else: link(s, acc)
        end
    end
  end.reverse()
  name-index(raw-array-from-list(lookup), locs-by-atom(lookup), locs-by-atom(located.filter(is-binding-site)))
end

data NameIndexError:
  | overlapping-sites(first :: NameSite, second :: NameSite)
end

fun in-source-order(sites :: List<NameSite>) -> List<NameSite>:
  doc: ```
       A merge sort by file and start. List.sort-by pivots on its first element, so on
       sites recorded in (reverse) source order it is quadratic.
       ```
  sites.stable-sort-by(lam(a, b): loc-before(a.l, b.l) end,
    lam(a, b): (a.l.source == b.l.source) and (a.l.start-char == b.l.start-char) end)
end

fun loc-before(a :: S.Srcloc, b :: S.Srcloc) -> Boolean:
  doc: "Source order across files: by file, then by start (Srcloc's before compares starts only)."
  if (a.source == b.source): a.before(b) else: a.source < b.source end
end

fun locs-by-atom(sites :: List<NameSite>) -> SD.StringDict<List<A.Loc>>:
  doc: "Each atom's distinct locs, in the order of sites (source order)."
  reversed = for fold(found from [SD.string-dict:], s from sites):
    k = s.atom.key()
    locs = found.get(k).or-else(empty)
    if is-link(locs) and (locs.first == s.l): found else: found.set(k, link(s.l, locs)) end
  end
  for fold(found from reversed, k from reversed.keys-list()): found.set(k, found.get-value(k).reverse()) end
end

fun same-site(a :: NameSite, b :: NameSite) -> Boolean:
  (a.l == b.l) and (a.atom.key() == b.atom.key())
end

empty-index = make-name-index(empty)
