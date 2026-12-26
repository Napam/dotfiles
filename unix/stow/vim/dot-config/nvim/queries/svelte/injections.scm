; extends

; Plain <script> (no lang=) → typescript. Stock query only handles lang="ts"/"js".
; TS is a superset of JS, so plain JS still highlights.
; WARN: require whitespace before lang= so data-lang= doesn't suppress the injection.
((script_element
  (start_tag) @_tag
  (raw_text) @injection.content)
  (#not-match? @_tag "\\_s+lang\\_s*\\=")
  (#set! injection.language "typescript"))

; Plain <style> (no lang=) → CSS.
((style_element
  (start_tag) @_tag
  (raw_text) @injection.content)
  (#not-match? @_tag "\\_s+lang\\_s*\\=")
  (#set! injection.language "css"))
