; extends

; SQL: db/sql, sqlx, pgx, gorm, bun, sqlc, ent. Matches both raw (`...`) and
; interpreted ("...") string literals by argument position.
; WARN: pattern matches by method *name* only; a custom non-SQL method named
; e.g. `Query` will get a false-positive injection.

; Query string is the first argument.
((call_expression
  function: (selector_expression
    field: (field_identifier) @_method)
  arguments: (argument_list
    .
    [
      (raw_string_literal
        (raw_string_literal_content) @injection.content)
      (interpreted_string_literal
        (interpreted_string_literal_content) @injection.content)
    ]))
  (#any-of? @_method
    "Exec" "Query" "QueryRow" "Prepare" "Select" "NamedExec" "NamedQuery" "MustExec" "Raw" "QueryRowx"
    "Queryx")
  (#set! injection.language "sql"))

; Query string is the second argument (context or destination first).
((call_expression
  function: (selector_expression
    field: (field_identifier) @_method)
  arguments: (argument_list
    .
    (_) @_first
    .
    [
      (raw_string_literal
        (raw_string_literal_content) @injection.content)
      (interpreted_string_literal
        (interpreted_string_literal_content) @injection.content)
    ]))
  (#any-of? @_method
    "ExecContext" "QueryContext" "QueryRowContext" "PrepareContext" "Select" "Get" "NamedExecContext"
    "NamedQueryContext")
  (#not-match? @_first "^\\s*[`\"]")
  (#set! injection.language "sql"))

; Query string is the third argument (context and destination first).
((call_expression
  function: (selector_expression
    field: (field_identifier) @_method)
  arguments: (argument_list
    .
    (_)
    .
    (_)
    .
    [
      (raw_string_literal
        (raw_string_literal_content) @injection.content)
      (interpreted_string_literal
        (interpreted_string_literal_content) @injection.content)
    ]))
  (#any-of? @_method "SelectContext" "GetContext")
  (#set! injection.language "sql"))

; regexp.MustCompile / regexp.Compile → regex
((call_expression
  function: (selector_expression
    operand: (identifier) @_pkg
    field: (field_identifier) @_fn)
  arguments: (argument_list
    .
    [
      (raw_string_literal
        (raw_string_literal_content) @injection.content)
      (interpreted_string_literal
        (interpreted_string_literal_content) @injection.content)
    ]))
  (#eq? @_pkg "regexp")
  (#any-of? @_fn "MustCompile" "Compile" "MatchString" "Match")
  (#set! injection.language "regex"))
