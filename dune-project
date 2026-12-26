(lang dune 3.17)

(name outcome-lang-headless)

(package
 (name outcome-lang-headless)
 (synopsis "The headless OS-effect runtime of Outcome Lang (ol-headless)")
 (allow_empty)
 (depends
  (ocaml (>= 5.0))
  (dune (>= 3.17))
  zarith
  sqlite3
  digestif
  yojson))

; the pinned outcome-lang's own (its compiler, ol; ./outcome-lang)
(package
 (name outcome-lang)
 (synopsis "The pinned outcome-lang, built from its copy in this tree")
 (allow_empty))
