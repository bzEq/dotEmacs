;;; lean-mode.el --- Major mode for the Lean 4 theorem prover -*- lexical-binding: t; -*-

;; Keywords: languages lean
;; Package-Requires: ((emacs "28.1"))

;;; Commentary:

;; A self-contained major mode for editing Lean 4 source files.
;;
;; Features:
;; - Font-lock highlighting for declarations, keywords, tactics, commands,
;;   attributes, types, numbers, strings, characters, and nested comments.
;; - Indentation for declarations, `by' blocks, bullets, pattern matches,
;;   `where' clauses, `do' blocks and `if'/`else' expressions.
;; - Imenu, `beginning-of-defun'/`end-of-defun' and `add-log-current-defun'
;;   support.
;; - Compilation support: `lean-compile' (C-c C-c) runs Lean on the current
;;   file (through `lake env' when inside a Lake project) and shows diagnostics
;;   in a compilation buffer; `lean-lake-build' (C-c C-b) runs `lake build'.
;; - Unicode symbol insertion with completion: `lean-insert-unicode' (C-c C-\).

;;; Code:

(require 'compile)
(require 'subr-x)

(defgroup lean nil
  "Major mode for editing Lean 4 source files."
  :group 'languages
  :prefix "lean-")

(defcustom lean-indent-offset 2
  "Number of spaces used for one level of Lean indentation."
  :type 'integer
  :group 'lean)

(defcustom lean-executable nil
  "Path to the Lean executable.
When nil, look for `lean' in `exec-path' and in ~/.elan/bin."
  :type '(choice (const :tag "Auto-detect" nil) (file :tag "Executable"))
  :group 'lean)

(defcustom lean-lake-executable nil
  "Path to the Lake executable.
When nil, look for `lake' in `exec-path' and in ~/.elan/bin."
  :type '(choice (const :tag "Auto-detect" nil) (file :tag "Executable"))
  :group 'lean)

(defcustom lean-unicode-symbols
  '(("forall" . "∀") ("exists" . "∃") ("lambda" . "λ")
    ("to" . "→") ("rightarrow" . "→") ("leftarrow" . "←")
    ("mapsto" . "↦") ("iff" . "↔") ("and" . "∧") ("or" . "∨")
    ("not" . "¬") ("le" . "≤") ("ge" . "≥") ("ne" . "≠")
    ("mem" . "∈") ("notin" . "∉") ("subset" . "⊆") ("supset" . "⊇")
    ("union" . "∪") ("inter" . "∩") ("emptyset" . "∅")
    ("times" . "×") ("circ" . "∘") ("cdot" . "·")
    ("equiv" . "≡") ("simeq" . "≃") ("approx" . "≈") ("sim" . "∼")
    ("bigsum" . "∑") ("bigprod" . "∏") ("infty" . "∞")
    ("partial" . "∂") ("nabla" . "∇")
    ("vdash" . "⊢") ("models" . "⊨") ("top" . "⊤") ("bot" . "⊥")
    ("langle" . "⟨") ("rangle" . "⟩")
    ("alpha" . "α") ("beta" . "β") ("gamma" . "γ") ("delta" . "δ")
    ("epsilon" . "ε") ("zeta" . "ζ") ("eta" . "η") ("theta" . "θ")
    ("iota" . "ι") ("kappa" . "κ") ("mu" . "μ") ("nu" . "ν")
    ("xi" . "ξ") ("pi" . "π") ("rho" . "ρ") ("sigma" . "σ")
    ("tau" . "τ") ("upsilon" . "υ") ("phi" . "φ") ("chi" . "χ")
    ("psi" . "ψ") ("omega" . "ω")
    ("Gamma" . "Γ") ("Delta" . "Δ") ("Theta" . "Θ")
    ("Lambda" . "Λ") ("Pi" . "Π") ("Sigma" . "Σ")
    ("Phi" . "Φ") ("Psi" . "Ψ") ("Omega" . "Ω")
    ("nat" . "ℕ") ("int" . "ℤ") ("rat" . "ℚ")
    ("real" . "ℝ") ("complex" . "ℂ"))
  "Alist mapping ASCII names to Unicode symbols for Lean input.
Used by `lean-insert-unicode'."
  :type '(alist :key-type string :value-type string)
  :group 'lean)

;;; Faces

(defface lean-declaration-face
  '((t :inherit font-lock-keyword-face))
  "Face for declaration keywords such as `def' and `theorem'."
  :group 'lean)

(defface lean-decl-name-face
  '((t :inherit font-lock-function-name-face))
  "Face for names in Lean declarations."
  :group 'lean)

(defface lean-tactic-face
  '((t :inherit font-lock-builtin-face))
  "Face for common Lean tactics."
  :group 'lean)

(defface lean-sorry-face
  '((t :inherit font-lock-warning-face :weight bold))
  "Face for `sorry' and `admit'."
  :group 'lean)

(defface lean-command-face
  '((t :inherit font-lock-preprocessor-face))
  "Face for commands such as `#check' and `#eval'."
  :group 'lean)

(defface lean-attribute-face
  '((t :inherit font-lock-preprocessor-face))
  "Face for attributes such as `@[simp]'."
  :group 'lean)

(defface lean-builtin-face
  '((t :inherit font-lock-type-face))
  "Face for built-in Lean types and constants."
  :group 'lean)

;; Font-lock evaluates face symbols in keyword specs, so bind the custom
;; face names as variables just like the built-in font-lock faces.
(defvar lean-declaration-face 'lean-declaration-face)
(defvar lean-decl-name-face 'lean-decl-name-face)
(defvar lean-tactic-face 'lean-tactic-face)
(defvar lean-sorry-face 'lean-sorry-face)
(defvar lean-command-face 'lean-command-face)
(defvar lean-attribute-face 'lean-attribute-face)
(defvar lean-builtin-face 'lean-builtin-face)

;;; Syntax table

(defvar lean-mode-syntax-table
  (let ((table (make-syntax-table)))
    ;; Comments: `--' line comments (style b) and nested `/- ... -/' block
    ;; comments (style n).  The character `-' participates in both kinds.
    (modify-syntax-entry ?- ". 123b" table)
    (modify-syntax-entry ?/ ". 14n" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?\r "> b" table)

    ;; Strings and escapes.
    (modify-syntax-entry ?\" "\"" table)
    (modify-syntax-entry ?\\ "\\" table)

    ;; Identifiers may contain primes, underscores, `!' and `?'.
    (modify-syntax-entry ?' "_" table)
    (modify-syntax-entry ?_ "_" table)
    (modify-syntax-entry ?! "_" table)
    (modify-syntax-entry ?? "_" table)

    ;; Operators and punctuation.
    (dolist (ch '(?+ ?* ?% ?& ?| ?^ ?< ?> ?~ ?@ ?$ ?# ?: ?. ?, ?\; ?= ?`))
      (modify-syntax-entry ch "." table))

    ;; Delimiters.
    (modify-syntax-entry ?\( "()" table)
    (modify-syntax-entry ?\) ")(" table)
    (modify-syntax-entry ?\[ "(]" table)
    (modify-syntax-entry ?\] ")[" table)
    (modify-syntax-entry ?\{ "(}" table)
    (modify-syntax-entry ?\} "){" table)
    (modify-syntax-entry ?⟨ "(⟩" table)
    (modify-syntax-entry ?⟩ ")⟨" table)
    (modify-syntax-entry ?⦃ "(⦄" table)
    (modify-syntax-entry ?⦄ ")⦃" table)
    (modify-syntax-entry ?⟪ "(⟫" table)
    (modify-syntax-entry ?⟫ ")⟪" table)
    table)
  "Syntax table for `lean-mode'.")

;;; Syntax properties (character literals)

(defconst lean--char-literal-regexp
  (concat "'\\(?:\\\\\\(?:u{[0-9a-fA-F]\\{1,6\\}}"
          "\\|x[0-9a-fA-F]\\{2\\}\\|[abfnrtv0'\"\\\\]\\)"
          "\\|[^'\\\\\n]\\)'")
  "Regexp matching a Lean character literal.")

(defun lean-syntax-propertize (start end)
  "Apply syntax properties for character literals between START and END."
  (goto-char start)
  (let ((case-fold-search nil))
    (while (re-search-forward lean--char-literal-regexp end t)
      (let ((open (match-beginning 0))
            (close (1- (match-end 0))))
        (if (or (save-excursion (nth 8 (syntax-ppss open)))
                (let ((prev (char-before open)))
                  (and prev (memq (char-syntax prev) '(?w ?_)))))
            ;; Not a character literal (e.g. the prime in `x' 'a'').
            ;; Resume right after the first quote so we do not skip a real
            ;; literal that follows.
            (goto-char (1+ open))
          (put-text-property open (1+ open)
                             'syntax-table (string-to-syntax "\""))
          (put-text-property close (1+ close)
                             'syntax-table (string-to-syntax "\"")))))))

;;; Font-lock

(defun lean--words-regexp (words)
  "Return a shy regexp group matching any word in WORDS."
  (concat "\\(?:" (mapconcat #'regexp-quote words "\\|") "\\)"))

(defconst lean--declaration-keywords
  '("def" "theorem" "lemma" "abbrev" "opaque" "axiom" "inductive"
    "coinductive" "structure" "class" "instance" "example")
  "Keywords that introduce declarations.")

(defconst lean--modifier-keywords
  '("private" "protected" "noncomputable" "partial" "unsafe"
    "local" "scoped" "mutual" "nonrec")
  "Modifiers that may prefix declarations.")

(defconst lean--reserved-keywords
  '("by" "fun" "let" "have" "show" "from" "if" "then" "else" "match"
    "with" "do" "return" "where" "in" "at" "using" "calc" "deriving"
    "extends" "import" "open" "namespace" "section" "end" "variable"
    "universe" "set_option" "attribute" "macro" "macro_rules" "syntax"
    "elab" "elab_rules" "notation" "infix" "infixl" "infixr" "prefix"
    "postfix" "tactic" "termination_by" "decreasing_by" "export"
    "initialize" "builtin_initialize" "register_option" "omit" "include"
    "declare_syntax_cat" "run_cmd" "for" "unless" "while" "repeat"
    "break" "continue" "await" "async" "unsafe")
  "Reserved keywords and commands in Lean 4.")

(defconst lean--tactic-keywords
  '("intro" "intros" "exact" "apply" "refine" "rw" "rewrite" "simp"
    "simp_all" "simp?" "simp_arith" "dsimp" "unfold" "change" "clear"
    "revert" "generalize" "specialize" "subst" "subst_vars" "rename_i"
    "rename" "cases" "rcases" "induction" "obtain" "constructor" "split"
    "left" "right" "use" "exists" "existsi" "injection" "injections"
    "exfalso" "contradiction" "assumption" "trivial" "rfl" "omega"
    "linarith" "nlinarith" "ring" "ring_nf" "norm_num" "norm_cast"
    "push_cast" "field_simp" "positivity" "bound" "gcongr" "decide"
    "native_decide" "aesop" "tauto" "itauto" "grind" "bv_decide"
    "bv_omega" "polyrith" "abel" "group" "noncomm_ring" "linear_combination"
    "measurability" "continuity" "fun_prop" "compute_degree" "by_cases"
    "by_contra" "by_contradiction" "split_ifs" "push_neg" "lift" "choose"
    "classical" "tautology" "interval_cases" "fin_cases" "convert" "ext"
    "funext" "congr" "symm" "trans" "done" "try" "repeat" "first"
    "all_goals" "any_goals" "focus" "case" "next" "exact?" "apply?"
    "rw?" "simp?")
  "Common Lean 4 tactics.")

(defconst lean--builtin-types
  '("Type" "Prop" "Sort" "True" "False" "Nat" "Int" "Int8" "Int16"
    "Int32" "Int64" "UInt8" "UInt16" "UInt32" "UInt64" "Float" "Bool"
    "String" "Char" "Unit" "Option" "List" "Array" "Fin" "ByteArray")
  "Built-in Lean types and constants highlighted by `lean-mode'.")

(defconst lean--command-names
  '("check" "check_failure" "eval" "print" "reduce" "synth" "guard_msgs"
    "exit" "help" "lint" "find" "load" "version")
  "Names of built-in `#' commands in Lean 4.")

(defconst lean--constant-keywords
  '("true" "false")
  "Lean boolean literals.")

(defconst lean--number-regexp
  (rx (group-n 1
               (or (seq "0" (any "xX") (+ (any "0123456789abcdefABCDEF_")))
                   (seq "0" (any "bB") (+ (any "01_")))
                   (seq "0" (any "oO") (+ (any "01234567_")))
                   (seq (+ (any "0123456789_"))
                        (optional "." (+ (any "0123456789_")))
                        (optional (any "eE") (optional (any "+-"))
                                  (+ (any "0123456789_"))))))))

(defun lean--match-number (limit)
  "Font-lock matcher for Lean numeric literals up to LIMIT.
Rejects projections such as `p.1' and digits glued to identifiers."
  (let (found)
    (while (and (not found) (re-search-forward lean--number-regexp limit t))
      (let* ((start (match-beginning 1))
             (end (match-end 1))
             (prev (char-before start))
             (next (char-after end)))
        (unless (or (eq prev ?.)
                    (and prev (memq (char-syntax prev) '(?w ?_)))
                    (and next (memq (char-syntax next) '(?w ?_))
                         (not (eq next ?.))))
          (set-match-data (list start end start end))
          (setq found t))))
    found))

(defconst lean-font-lock-keywords
  (list
   ;; Attributes: @[simp, norm_cast]
   '("@\\[[^]\n]*\\]" (0 lean-attribute-face))
   ;; Declarations with a name.
   (list (concat "\\_<\\("
                 (lean--words-regexp
                  '("def" "theorem" "lemma" "abbrev" "opaque" "axiom"
                    "inductive" "coinductive" "structure" "class"))
                 "\\)\\_>[ \t]+\\([[:alnum:]_'!?₀-₉][[:alnum:]_'!?.₀-₉]*\\)")
         '(1 lean-declaration-face)
         '(2 lean-decl-name-face))
   ;; Named instances.
   (list (concat "\\_<\\(instance\\)\\_>[ \t]+\\(?:([^)\n]*)[ \t]+\\)?"
                 "\\([[:alnum:]_'!?₀-₉][[:alnum:]_'!?.₀-₉]*\\)")
         '(1 lean-declaration-face)
         '(2 lean-decl-name-face))
   ;; Any remaining declaration keyword (e.g. anonymous instances, examples).
   (list (concat "\\_<\\("
                 (lean--words-regexp lean--declaration-keywords)
                 "\\)\\_>")
         '(1 lean-declaration-face))
   ;; Commands: #check, #eval, ...
   (list (concat "#" (lean--words-regexp lean--command-names) "\\_>")
         '(0 lean-command-face))
   ;; `sorry' and `admit' stand out.
   '("\\_<\\(?:sorry\\|admit\\)\\_>" (0 lean-sorry-face))
   ;; Built-in types and constants.
   (list (concat "\\_<" (lean--words-regexp lean--builtin-types) "\\_>")
         '(0 lean-builtin-face))
   ;; Reserved words.
   (list (concat "\\_<" (lean--words-regexp lean--reserved-keywords) "\\_>")
         '(0 font-lock-keyword-face))
   ;; Modifiers.
   (list (concat "\\_<" (lean--words-regexp lean--modifier-keywords) "\\_>")
         '(0 font-lock-keyword-face))
   ;; Binder symbols.
   '("[λ∀∃]" (0 font-lock-keyword-face))
   ;; Tactics.
   (list (concat "\\_<" (lean--words-regexp lean--tactic-keywords) "\\_>")
         '(0 lean-tactic-face))
   ;; Boolean literals.
   (list (concat "\\_<" (lean--words-regexp lean--constant-keywords) "\\_>")
         '(0 font-lock-constant-face))
   ;; Numbers.
   `(lean--match-number (0 'font-lock-number-face)))
  "Font-lock keywords for `lean-mode'.")

(defun lean-font-lock-syntactic-face (state)
  "Return the syntactic face for STATE in `lean-mode'.
Doc comments (`/--' and `/-!') use `font-lock-doc-face'."
  (cond
    ((nth 3 state) font-lock-string-face)
    ((nth 4 state)
     (save-excursion
       (goto-char (nth 8 state))
       (if (looking-at "/-[-!]")
           font-lock-doc-face
         font-lock-comment-face)))))

;;; Indentation

(defconst lean--top-level-keywords
  '("import" "namespace" "section" "end" "open" "variable" "universe"
    "set_option" "attribute" "export" "mutual" "private" "protected"
    "noncomputable" "partial" "unsafe" "local" "scoped" "def" "theorem"
    "lemma" "abbrev" "opaque" "axiom" "inductive" "coinductive" "structure"
    "class" "instance" "example" "macro" "macro_rules" "syntax" "elab"
    "elab_rules" "notation" "infix" "infixl" "infixr" "prefix" "postfix"
    "tactic" "initialize" "builtin_initialize" "register_option"
    "declare_syntax_cat" "termination_by" "decreasing_by" "run_cmd"
    "add_decl_doc" "register_simp_attr" "omit" "include" "init")
  "Keywords that start a top-level Lean command or declaration.")

(defconst lean--block-opener-regexp
  (concat "\\(?:\\_<by\\_>\\|\\_<where\\_>\\|\\_<do\\_>\\|\\_<then\\_>"
          "\\|\\_<else\\_>\\|\\_<with\\_>\\|\\_<calc\\_>"
          "\\|\\_<decreasing_by\\_>\\|\\_<termination_by\\_>"
          "\\|:=\\|=>\\|↦\\)\\'")
  "Regexp matching line endings that open an indented block.")

(defconst lean--continuation-operator-regexp
  (concat "\\(?:→\\|->\\|←\\|<-\\|↔\\|<->\\|↦\\|∧\\|∨\\|×\\|∘\\|⊕\\|⊗"
          "\\|≤\\|≥\\|≠\\|=\\|<\\|>\\|,\\|\\+\\|-\\|\\*\\|/\\|++\\|::\\)\\'")
  "Regexp matching line endings that continue an expression.")

(defconst lean--goal-splitting-tactics
  '("by_cases" "cases" "induction" "rcases" "split" "constructor" "apply"
    "refine" "obtain" "match" "by_contra" "by_contradiction"
    "interval_cases" "fin_cases" "lift" "choose" "injection" "injections")
  "Tactics that commonly create several goals for bullet lines.")

;;; Indentation helpers

(defconst lean--tactic-line-keywords
  (append lean--tactic-keywords
          '("have" "show" "suffices" "let" "calc" "replace" "rename"
            "swap" "rotate_left" "rotate_right"))
  "Tactics and tactic-level commands that can start a proof line.")

(defconst lean--closing-tactics
  '("exact" "rfl" "assumption" "contradiction" "omega" "linarith"
    "nlinarith" "ring" "ring_nf" "norm_num" "decide" "native_decide"
    "trivial" "tauto" "aesop" "done")
  "Tactics that usually close the current goal.")

(defconst lean--soft-closing-tactics
  '("simp" "simp_all" "dsimp" "rw" "rewrite" "simp_arith")
  "Tactics that may close a goal, typically at the end of a `have' block.")

(defconst lean--proof-search-tactics
  '("contradiction" "omega" "linarith" "nlinarith" "ring" "ring_nf"
    "norm_num" "decide" "native_decide" "tauto" "aesop" "positivity"
    "gcongr" "bound")
  "Tactics that usually finish a proof by search or arithmetic.")

(defun lean--line-blank-p (line-begin)
  "Return non-nil if line at LINE-BEGIN contains only whitespace."
  (save-excursion
    (goto-char line-begin)
    (skip-chars-forward " \t")
    (eolp)))

(defun lean--comment-only-line-p (line-begin)
  "Return non-nil if line at LINE-BEGIN contains no code."
  (save-excursion
    (goto-char line-begin)
    (let ((state (syntax-ppss (line-beginning-position))))
      (skip-chars-forward " \t")
      (or (eolp)
          (nth 4 (syntax-ppss (point)))
          (and (not (nth 3 state))
               (looking-at "--\\|/-"))))))

(defun lean--line-code (line-begin)
  "Return the code text of line at LINE-BEGIN.
Leading whitespace and any trailing comment are removed."
  (save-excursion
    (goto-char line-begin)
    (skip-chars-forward " \t")
    (let* ((start (point))
           (line-end (line-end-position))
           (scan-end (max start (1- line-end)))
           (state (and (< start line-end) (syntax-ppss scan-end)))
           (code-end (if (and state (nth 4 state)
                              (>= (nth 8 state) start))
                         (nth 8 state)
                       line-end)))
      (string-trim (buffer-substring-no-properties start code-end)))))

(defun lean--previous-code-line (from)
  "Return the start of the previous nonblank, non-comment-only line before FROM.
Returns nil if there is none."
  (save-excursion
    (goto-char from)
    (let ((result nil))
      (while (and (not result) (zerop (forward-line -1)))
        (let ((begin (point)))
          (unless (or (lean--line-blank-p begin)
                      (lean--comment-only-line-p begin))
            (setq result begin))))
      result)))

(defun lean--top-level-line-p (code)
  "Return non-nil if CODE starts a top-level command or declaration."
  (and (> (length code) 0)
       (or (eq (aref code 0) ?#)
           (string-prefix-p "@[" code)
           (string-match-p "\\`deriving\\_>[ \t]+instance\\_>" code)
           (and (string-match-p
                 (concat "\\`" (lean--words-regexp lean--top-level-keywords)
                         "\\_>")
                 code)
                ;; `open Foo in' is a term-level command, not top-level.
                (not (and (string-match-p "\\`open\\_>" code)
                          (string-match-p "\\_<in\\_>" code)))))))

(defun lean--block-opener-p (code)
  "Return non-nil if CODE ends with a block-opening token."
  (and (> (length code) 0)
       (string-match-p lean--block-opener-regexp code)))

(defun lean--continuation-operator-p (code)
  "Return non-nil if CODE ends with a continuing operator."
  (and (> (length code) 0)
       (string-match-p lean--continuation-operator-regexp code)))

(defun lean--first-word (code)
  "Return the first identifier-like word in CODE, or nil."
  (when (string-match "\\`[[:alnum:]_'!?₀-₉]+" code)
    (match-string 0 code)))

(defun lean--focus-line-p (code)
  "Return non-nil if CODE is a bullet or `case'/`next' line."
  (or (string-prefix-p "·" code)
      (string-match-p "\\`\\(?:case\\|next\\)\\_>" code)))

(defun lean--tactic-splits-goals-p (code)
  "Return non-nil if tactic CODE is likely to create several goals."
  (let ((inner (if (string-prefix-p "·" code)
                   (string-trim (substring code (length "·")))
                 code)))
    (and (member (lean--first-word inner) lean--goal-splitting-tactics)
         t)))

(defun lean--line-indent (line-begin)
  "Return the indentation of the line at LINE-BEGIN."
  (save-excursion
    (goto-char line-begin)
    (current-indentation)))

(defun lean--declaration-start-pattern ()
  "Return a regexp matching the beginning of a declaration."
  (concat "\\(?:@\\[[^]\n]*\\][ \t]*\\)*"
          "\\(?:\\(?:"
          (lean--words-regexp lean--modifier-keywords)
          "\\)[ \t]+\\)*"
          (lean--words-regexp lean--declaration-keywords)
          "\\_>"))

(defun lean--declaration-line-at-or-before (line-begin)
  "Return (INDENT . LINE-BEGIN) of the declaration at or before LINE-BEGIN.
Return nil if no declaration is found."
  (let ((line line-begin)
        (result nil)
        (done nil)
        (pattern (concat "\\`" (lean--declaration-start-pattern))))
    (while (and line (not result) (not done))
      (let ((code (lean--line-code line))
            (ind (lean--line-indent line)))
        (cond
          ((string-match-p pattern code)
           (setq result (cons ind line)))
          ((and (lean--top-level-line-p code) (= ind 0))
           (setq done t))
          (t (setq line (lean--previous-code-line line))))))
    result))

(defun lean--header-break-p (code)
  "Return non-nil if CODE ends the header part of a declaration."
  (or (string-prefix-p "|" code)
      (lean--focus-line-p code)
      (string-match-p ":=" code)
      (string-match-p "=>" code)
      (lean--block-opener-p code)))

(defun lean--declaration-header-p (decl-line line-begin)
  "Return non-nil if LINE-BEGIN belongs to the header of DECL-LINE."
  (if (= decl-line line-begin)
      t
    (let ((code (lean--line-code line-begin)))
      (and (not (string-prefix-p "|" code))
           (not (lean--focus-line-p code))
           (save-excursion
             (let ((ok (not (lean--header-break-p
                             (lean--line-code decl-line))))
                   (end (progn (goto-char line-begin)
                               (line-beginning-position))))
               (goto-char decl-line)
               (while (and ok (< (point) end))
                 (forward-line 1)
                 (when (and (< (point) end)
                            (not (lean--line-blank-p (point)))
                            (not (lean--comment-only-line-p (point))))
                   (when (lean--header-break-p
                          (lean--line-code (point)))
                     (setq ok nil))))
               ok))))))

(defun lean--block-anchor (line-begin indent code)
  "Return (BASE . OUTER) if LINE-BEGIN opens a block or is a focus line.
BASE is the body indentation of the block; OUTER is the indentation to
return to once the block is finished."
  (cond
    ((or (string-prefix-p "|" code) (lean--focus-line-p code))
     (cons (+ indent lean-indent-offset) indent))
    ((lean--block-opener-p code)
     (let ((decl (lean--declaration-line-at-or-before line-begin)))
       (if (and decl (lean--declaration-header-p (cdr decl) line-begin))
           (cons (+ (car decl) lean-indent-offset) (car decl))
         (cons (+ indent lean-indent-offset) indent))))
    (t nil)))

(defun lean--block-indent-after (line-begin indent code)
  "Return the body indentation opened by the line at LINE-BEGIN."
  (let ((anchor (lean--block-anchor line-begin indent code)))
    (if anchor (car anchor) (+ indent lean-indent-offset))))

(defun lean--focus-content-column (indent code)
  "Return the column at which the content of focus line CODE starts.
INDENT is the indentation of the focus line."
  (if (string-prefix-p "·" code)
      (let* ((after (substring code (length "·")))
             (trimmed (string-trim-left after)))
        (+ indent (length "·") (- (length after) (length trimmed))))
    indent))

(defun lean--tactic-line-p (code)
  "Return non-nil if CODE starts with a tactic keyword."
  (let ((code (if (string-prefix-p "·" code)
                  (string-trim (substring code (length "·")))
                code)))
    (and (member (lean--first-word code) lean--tactic-line-keywords) t)))

(defun lean--last-tactic-word (code)
  "Return the first word of the last `;'-separated tactic in CODE."
  (let* ((code (if (string-prefix-p "·" code)
                   (string-trim (substring code (length "·")))
                 code))
         (parts (split-string code ";" t "[ \t\n]+"))
         (last (string-trim (car (last parts)))))
    (lean--first-word last)))

(defun lean--tactic-closes-goal-p (code)
  "Return non-nil if tactic CODE likely closes the current goal."
  (and (member (lean--last-tactic-word code) lean--closing-tactics) t))

(defun lean--tactic-soft-closes-p (code)
  "Return non-nil if tactic CODE may close the current goal."
  (and (member (lean--last-tactic-word code) lean--soft-closing-tactics) t))

(defun lean--proof-search-tactic-p (code)
  "Return non-nil if CODE starts with a proof-search closing tactic."
  (and (member (lean--last-tactic-word code) lean--proof-search-tactics) t))

(defun lean--soft-anchor-p (line-begin)
  "Return non-nil if LINE-BEGIN opens a `have'-like nested block."
  (let ((word (lean--first-word (lean--line-code line-begin))))
    (member word '("have" "let" "suffices" "calc" "show"))))

(defun lean--find-enclosing-focus-line (from max-indent)
  "Find the nearest focus line before FROM with indentation <= MAX-INDENT.
Return its line beginning, or nil."
  (save-excursion
    (let ((line (lean--previous-code-line from))
          (found nil)
          (done nil))
      (while (and line (not found) (not done))
        (let ((ind (lean--line-indent line))
              (code (lean--line-code line)))
          (cond
            ((and (lean--focus-line-p code) (<= ind max-indent))
             (setq found line))
            ((and (lean--top-level-line-p code) (= ind 0))
             (setq done t))
            (t (setq line (lean--previous-code-line line))))))
      found)))

(defun lean--find-enclosing-block-base (from limit)
  "Return the body indentation of the nearest enclosing block below LIMIT."
  (save-excursion
    (let ((line (lean--previous-code-line from))
          (found nil)
          (done nil))
      (while (and line (not found) (not done))
        (let* ((code (lean--line-code line))
               (ind (lean--line-indent line))
               (anchor (lean--block-anchor line ind code))
               (base (car anchor)))
          (cond
            ((and base (< base limit))
             (setq found base))
            ((and (lean--top-level-line-p code) (= ind 0))
             (setq done t))
            (t (setq line (lean--previous-code-line line))))))
      found)))

(defun lean--find-enclosing-anchor (from base-target)
  "Find the nearest block anchor before FROM with body base BASE-TARGET.
Return (OUTER . LINE-BEGIN) for the anchor, or nil."
  (save-excursion
    (let ((line (lean--previous-code-line from))
          (found nil)
          (done nil))
      (while (and line (not found) (not done))
        (let* ((code (lean--line-code line))
               (ind (lean--line-indent line))
               (anchor (lean--block-anchor line ind code))
               (base (car anchor)))
          (cond
            ((and base (= base base-target))
             (setq found (cons (cdr anchor) line)))
            ((and base (< base base-target))
             (setq done t))
            ((and (lean--top-level-line-p code) (= ind 0))
             (setq done t))
            (t (setq line (lean--previous-code-line line))))))
      found)))

(defun lean--completed-by-cases-indent (bullet-line)
  "If BULLET-LINE finishes a `by_cases' group, return the outer indent."
  (save-excursion
    (let* ((base (lean--line-indent bullet-line))
           (line (lean--previous-code-line bullet-line))
           (sibling-count 1)
           (opener nil)
           (done nil))
      (when (string-prefix-p "·" (lean--line-code bullet-line))
        (while (and line (not opener) (not done))
          (let ((code (lean--line-code line))
                (ind (lean--line-indent line)))
            (cond
              ((> ind base)
               (setq line (lean--previous-code-line line)))
              ((= ind base)
               (cond
                 ((and (lean--focus-line-p code)
                       (string-prefix-p "·" code))
                  (setq sibling-count (1+ sibling-count))
                  (setq line (lean--previous-code-line line)))
                 ((string-match-p "\\`by_cases\\_>" code)
                  (setq opener line))
                 (t (setq done t))))
              (t (setq done t)))))
        (when (and opener (>= sibling-count 2))
          (let ((l (lean--previous-code-line opener))
                (parent nil)
                (stop nil))
            (while (and l (not parent) (not stop))
              (let ((code (lean--line-code l))
                    (ind (lean--line-indent l)))
                (cond
                  ((and (lean--focus-line-p code) (< ind base))
                   (setq parent ind))
                  ((and (lean--top-level-line-p code) (= ind 0))
                   (setq stop t))
                  (t (setq l (lean--previous-code-line l))))))
            (or parent base)))))))

(defun lean--focus-indent (bol prev prev-ind prev-code)
  "Compute indentation for a bullet/focus line after PREV-CODE.
BOL is the current line beginning, PREV the previous code line start,
and PREV-IND is the previous line's indent."
  (cond
    ;; Previous line is itself a focus line.
    ((lean--focus-line-p prev-code)
     (let ((content-col (lean--focus-content-column prev-ind prev-code)))
       (cond
         ((lean--tactic-splits-goals-p prev-code)
          (max content-col (+ prev-ind lean-indent-offset)))
         ((lean--block-opener-p prev-code)
          (if (string-prefix-p "·" prev-code)
              content-col
            (+ content-col lean-indent-offset)))
         (t prev-ind))))
    ;; Previous line opened a block.
    ((lean--block-opener-p prev-code)
     (lean--block-indent-after prev prev-ind prev-code))
    (t
     (let* ((focus-line (lean--find-enclosing-focus-line bol prev-ind))
            (bullet-indent (and focus-line (lean--line-indent focus-line))))
       (cond
         (bullet-indent
          (cond
            ((lean--tactic-closes-goal-p prev-code)
             (or (lean--completed-by-cases-indent focus-line)
                 (let* ((anchor (lean--find-enclosing-anchor
                                 prev prev-ind))
                        (outer (car anchor)))
                   (if (and outer (> outer 0) (< outer bullet-indent))
                       outer
                     bullet-indent))))
            ((and (> prev-ind bullet-indent)
                  (not (lean--tactic-splits-goals-p prev-code)))
             bullet-indent)
            ((lean--tactic-splits-goals-p prev-code) prev-ind)
            (t bullet-indent)))
         (t
          (cond
            ((and (not (lean--tactic-line-p prev-code))
                  (not (lean--focus-line-p prev-code)))
             (or (lean--find-enclosing-block-base bol prev-ind)
                 prev-ind))
            ((or (lean--tactic-closes-goal-p prev-code)
                 (lean--tactic-soft-closes-p prev-code))
             (let* ((anchor (lean--find-enclosing-anchor prev prev-ind))
                    (outer (car anchor)))
               (if (and anchor (> outer 0)
                        (or (lean--tactic-closes-goal-p prev-code)
                            (lean--soft-anchor-p (cdr anchor))))
                   outer
                 prev-ind)))
            (t prev-ind))))))))

(defun lean--bar-pattern-head (code)
  "Return the constructor pattern head of a `|' line CODE."
  (when (string-match "\\`|\\s-+\\([^ \t\n=()]+\\)" code)
    (match-string 1 code)))

(defun lean--known-complete-branch-group-p (codes)
  "Return non-nil if bar lines CODES form a known complete two-branch group."
  (when (= (length codes) 2)
    (let* ((heads (mapcar #'lean--bar-pattern-head codes))
           (sorted (sort (copy-sequence heads) #'string<)))
      (or (member sorted '(("cons" "nil") ("none" "some")
                           ("false" "true") ("inl" "inr")))
          (and (member "[]" heads)
               (let ((has-cons nil))
                 (dolist (code codes)
                   (when (string-match-p "::" code)
                     (setq has-cons t)))
                 has-cons))))))

(defun lean--complete-two-branch-group-p (prev)
  "If line PREV is the final bar of a complete two-branch group, return its opener."
  (save-excursion
    (let* ((prev-ind (lean--line-indent prev))
           (codes nil)
           (line prev)
           (opener nil)
           (done nil))
      (while (and line (not opener) (not done))
        (let ((code (lean--line-code line))
              (ind (lean--line-indent line)))
          (cond
            ((and (string-prefix-p "|" code) (= ind prev-ind))
             (push code codes)
             (setq line (lean--previous-code-line line)))
            ((> ind prev-ind)
             (setq line (lean--previous-code-line line)))
            ((and (<= ind prev-ind)
                  (string-match-p "\\_<with\\_>\\'" code)
                  (member (lean--first-word code)
                          '("match" "cases" "induction" "rcases")))
             (setq opener line))
            (t (setq done t)))))
      (and opener
           (lean--known-complete-branch-group-p codes)
           opener))))

(defun lean--bar-outer-indent (opener prev-ind)
  "Return the indentation of the bar group enclosing OPENER above PREV-IND."
  (save-excursion
    (let ((line (lean--previous-code-line opener))
          (found nil)
          (done nil)
          (pattern (concat "\\`" (lean--declaration-start-pattern))))
      (while (and line (not found) (not done))
        (let ((code (lean--line-code line))
              (ind (lean--line-indent line)))
          (cond
            ((and (string-prefix-p "|" code) (< ind prev-ind))
             (setq found ind))
            ((or (string-match-p pattern code)
                 (and (lean--top-level-line-p code) (= ind 0)))
             (setq found (+ ind lean-indent-offset)))
            (t (setq line (lean--previous-code-line line))))))
      (or found prev-ind))))

(defun lean--bar-indent (bol prev prev-ind prev-code)
  "Compute indentation for a `|' alternative line.
BOL is the current line beginning, PREV the previous code line start,
and PREV-IND and PREV-CODE describe the previous code line."
  (cond
    ;; After `match ... with', align with the `match' line; after
    ;; `inductive ... where', indent one level.
    ((lean--focus-line-p prev-code)
     (if (string-match-p "\\_<with\\_>\\'" prev-code)
         (lean--focus-content-column prev-ind prev-code)
       (+ prev-ind lean-indent-offset)))
    ((lean--block-opener-p prev-code)
     (if (string-match-p "\\_<with\\_>\\'" prev-code)
         prev-ind
       (+ prev-ind lean-indent-offset)))
    ((string-prefix-p "|" prev-code)
     (let ((opener (lean--complete-two-branch-group-p prev)))
       (if opener
           (lean--bar-outer-indent opener prev-ind)
         prev-ind)))
    (t
     ;; Scan back within the current declaration for an outer alternative,
     ;; or for the declaration header itself.
     (save-excursion
       (let ((line (lean--previous-code-line bol))
             (found nil)
             (done nil)
             (pattern (concat "\\`" (lean--declaration-start-pattern))))
         (while (and line (not found) (not done))
           (let ((code (lean--line-code line))
                 (ind (lean--line-indent line)))
             (cond
               ((string-match-p pattern code)
                (setq found (+ ind lean-indent-offset)))
               ((and (string-prefix-p "|" code) (<= ind prev-ind))
                (setq found ind))
               ((and (lean--top-level-line-p code) (<= ind 0))
                (setq found (+ ind lean-indent-offset)))
               (t (setq line (lean--previous-code-line line))))))
         (or found (+ prev-ind lean-indent-offset)))))))

(defun lean--where-indent (bol)
  "Return the indentation for a `where' line at BOL."
  (save-excursion
    (let ((line (lean--previous-code-line bol))
          (pattern (concat "\\`" (lean--declaration-start-pattern)))
          (found nil)
          (done nil))
      (while (and line (not found) (not done))
        (let ((code (lean--line-code line))
              (ind (lean--line-indent line)))
          (cond
            ((string-match-p pattern code)
             (setq found ind))
            ((and (lean--top-level-line-p code) (<= ind 0))
             (setq done t))
            (t (setq line (lean--previous-code-line line))))))
      (or found 0))))

(defun lean--else-indent (prev prev-ind)
  "Return indentation for an `else' line after PREV with indent PREV-IND."
  (save-excursion
    (let ((line (lean--previous-code-line prev))
          (found nil))
      (while (and line (not found))
        (let ((code (lean--line-code line))
              (ind (lean--line-indent line)))
          (when (and (< ind prev-ind)
                     (or (string-match-p "\\_<if\\_>" code)
                         (string-match-p "\\`else\\_>" code)))
            (setq found ind)))
        (unless found
          (setq line (lean--previous-code-line line))))
      (or found (max 0 (- prev-ind lean-indent-offset))))))

(defun lean--inline-by-p (code)
  "Return non-nil if CODE contains `:= by' or `=> by' with code after it."
  (and (string-match-p "\\(?::=\\|=>\\)[ \t]*by\\_>" code)
       (not (lean--block-opener-p code))))

(defun lean--compute-indentation ()
  "Compute the indentation for the current line."
  (save-excursion
    (let* ((bol (line-beginning-position))
           (state (syntax-ppss bol))
           (in-string (nth 3 state))
           (in-comment (nth 4 state))
           (comment-start (nth 8 state))
           (open-paren (nth 1 state))
           (indent (current-indentation))
           (first (progn
                    (goto-char bol)
                    (skip-chars-forward " \t")
                    (point)))
           (ch (char-after first))
           (code (lean--line-code bol)))
      (cond
        ;; Preserve indentation inside multiline strings and block comments.
        ((and in-string (< (nth 8 state) bol)) indent)
        ((and in-comment (< comment-start bol)) indent)
        ;; A closing delimiter aligns with its opening delimiter.
        ((and open-paren (< open-paren bol)
              (memq ch '(?\) ?\] ?\} ?⟩ ?⦄ ?⟫)))
         (save-excursion
           (goto-char open-paren)
           (current-column)))
        ;; Inside parentheses opened on an earlier line.
        ((and open-paren (< open-paren bol))
         (save-excursion
           (goto-char open-paren)
           (+ (current-column) 1)))
        (t
         (let ((prev (lean--previous-code-line bol)))
           (if (null prev)
               0
             (let* ((prev-ind (lean--line-indent prev))
                    (prev-code (lean--line-code prev))
                    (decl (lean--declaration-line-at-or-before prev))
                    (decl-indent (car decl))
                    (decl-header (and decl
                                      (lean--declaration-header-p
                                       (cdr decl) prev)))
                    (tactic-line (lean--tactic-line-p code))
                    (prev-tactic (lean--tactic-line-p prev-code)))
               (cond
                 ((lean--top-level-line-p code) 0)
                 ((lean--focus-line-p code)
                  (lean--focus-indent bol prev prev-ind prev-code))
                 ((string-prefix-p "|" code)
                  (lean--bar-indent bol prev prev-ind prev-code))
                 ((string-match-p "\\`where\\_>" code)
                  (lean--where-indent bol))
                 ((string-match-p "\\`else\\_>" code)
                  (lean--else-indent prev prev-ind))
                 ((lean--focus-line-p prev-code)
                  (let ((content-col
                         (lean--focus-content-column prev-ind prev-code)))
                    (if (or (lean--block-opener-p prev-code)
                            (lean--continuation-operator-p prev-code)
                            (and (string-suffix-p ":" prev-code)
                                 (not (string-suffix-p "::" prev-code))))
                        (+ content-col lean-indent-offset)
                      (+ prev-ind lean-indent-offset))))
                 ((lean--block-opener-p prev-code)
                  (lean--block-indent-after prev prev-ind prev-code))
                 ((lean--inline-by-p prev-code)
                  (+ prev-ind lean-indent-offset))
                 ((string-suffix-p ":" prev-code)
                  (if (string-suffix-p "::" prev-code)
                      (+ prev-ind lean-indent-offset)
                    (if decl-header
                        (+ decl-indent 4)
                      (+ prev-ind lean-indent-offset))))
                 ((lean--continuation-operator-p prev-code)
                  (if (and decl-header
                           (> prev-ind (+ decl-indent 4))
                           (not (string-suffix-p "=" prev-code)))
                      prev-ind
                    (+ prev-ind lean-indent-offset)))
                 ((and decl-header (not (lean--block-opener-p prev-code)))
                  (+ decl-indent 4))
                 ((and tactic-line
                       (not prev-tactic)
                       (not (lean--focus-line-p prev-code)))
                  (or (lean--find-enclosing-block-base bol prev-ind)
                      prev-ind))
                 ((and tactic-line
                       (or (lean--tactic-closes-goal-p prev-code)
                           (lean--tactic-soft-closes-p prev-code))
                       (> prev-ind 0))
                  (let* ((anchor (lean--find-enclosing-anchor
                                  prev prev-ind))
                         (outer (car anchor)))
                    (if (and anchor (> outer 0)
                             (or (lean--tactic-closes-goal-p prev-code)
                                 (and (lean--soft-anchor-p (cdr anchor))
                                      (not (lean--proof-search-tactic-p
                                            code)))))
                        outer
                      prev-ind)))
                 ((and (> (length code) 0)
                       (memq (aref code 0) '(?\( ?\[ ?\{)))
                  (+ prev-ind lean-indent-offset))
                 (t prev-ind))))))))))

(defun lean-indent-line ()
  "Indent the current line as Lean code."
  (interactive)
  (indent-line-to (lean--compute-indentation)))

;;; Navigation and Imenu

(defconst lean--defun-start-regexp
  (concat "^[ \t]*\\(?:@\\[[^]\n]*\\][ \t]*\\)*"
          "\\(?:\\(?:"
          (lean--words-regexp lean--modifier-keywords)
          "\\)[ \t]+\\)*"
          "\\(" (lean--words-regexp
                 '("def" "theorem" "lemma" "abbrev" "opaque" "axiom"
                   "inductive" "coinductive" "structure" "class"
                   "instance" "example" "macro" "macro_rules" "syntax"
                   "elab" "elab_rules" "notation" "infix" "infixl"
                   "infixr" "prefix" "postfix" "tactic"))
          "\\_>\\)")
  "Regexp matching the start of a Lean definition or command.")

(defun lean--defun-line-p ()
  "Return non-nil if the current line starts a definition."
  (save-excursion
    (beginning-of-line)
    (and (looking-at lean--defun-start-regexp)
         (not (nth 8 (syntax-ppss (line-beginning-position)))))))

(defun lean--search-defun-backward ()
  "Move to the start of the nearest definition line at or before point.
Return non-nil if a definition line was found."
  (let ((found nil)
        (done nil))
    (while (and (not found) (not done))
      (if (lean--defun-line-p)
          (progn (beginning-of-line) (setq found t))
        (if (bobp)
            (setq done t)
          (forward-line -1))))
    found))

(defun lean-beginning-of-defun (&optional arg)
  "Move to the beginning of the current or ARG-th previous definition."
  (interactive "p")
  (let ((n (or arg 1)))
    (if (< n 0)
        (lean-end-of-defun (- n))
      (dotimes (_ n)
        (beginning-of-line)
        ;; At the start of a definition line, go to the previous definition;
        ;; elsewhere inside a definition, go to its own beginning.
        (when (and (lean--defun-line-p)
                   (<= (point)
                       (save-excursion
                         (skip-chars-forward " \t")
                         (point)))
                   (not (bobp)))
          (forward-line -1))
        (unless (lean--search-defun-backward)
          (goto-char (point-min)))))))

(defun lean-end-of-defun (&optional arg)
  "Move to the end of the current or ARG-th next definition."
  (interactive "p")
  (let ((n (if arg arg 1)))
    (if (< n 0)
        (lean-beginning-of-defun (- n))
      (dotimes (_ n)
        (let ((found nil))
          (forward-line 1)
          (while (and (not found) (< (point) (point-max)))
            (if (lean--defun-line-p)
                (progn (beginning-of-line) (setq found t))
              (forward-line 1)))
          (unless found (goto-char (point-max))))))))

(defun lean--imenu-regexp ()
  "Return the imenu regexp for Lean declarations."
  (concat "^\\s-*"
          (lean--declaration-start-pattern)
          "\\s-+\\([[:alnum:]_'!?₀-₉][[:alnum:]_'!?.₀-₉]*\\)"))

(defun lean-current-defun-name ()
  "Return the name of the Lean definition at point, or nil."
  (save-excursion
    (let ((found nil)
          (line (line-beginning-position))
          (pattern (concat "\\`\\(?:@\\[[^]\n]*\\][ \t]*\\)*"
                           "\\(?:\\(?:"
                           (lean--words-regexp lean--modifier-keywords)
                           "\\)[ \t]+\\)*"
                           "\\("
                           (lean--words-regexp lean--declaration-keywords)
                           "\\)\\_>[ \t]+"
                           "\\([[:alnum:]_'!?₀-₉][[:alnum:]_'!?.₀-₉]*\\)")))
      (while (and line (not found))
        (let ((code (lean--line-code line)))
          (when (string-match pattern code)
            (setq found (match-string 2 code))))
        (if (or found (bobp))
            (setq line nil)
          (setq line (lean--previous-code-line line))))
      found)))

;;; Unicode input

(defun lean-insert-unicode (name)
  "Insert a Unicode Lean symbol named NAME.
Interactively, prompt with completion over `lean-unicode-symbols'.
An unknown NAME is inserted literally, with a leading backslash removed."
  (interactive
   (list (completing-read "Lean symbol: " lean-unicode-symbols nil nil nil nil)))
  (let* ((key (string-remove-prefix "\\" (or name "")))
         (symbol (cdr (assoc key lean-unicode-symbols))))
    (insert (or symbol key))))

;;; Compilation

(defun lean--find-program (name custom)
  "Find program NAME, honoring CUSTOM path when set."
  (or (and custom (file-executable-p custom) custom)
      (executable-find name)
      (let ((candidate (expand-file-name name "~/.elan/bin")))
        (and (file-executable-p candidate) candidate))))

(defun lean-executable ()
  "Return the path to the Lean executable."
  (or (lean--find-program "lean" lean-executable)
      (user-error "Lean executable not found; customize `lean-executable'")))

(defun lean-lake-executable ()
  "Return the path to the Lake executable."
  (or (lean--find-program "lake" lean-lake-executable)
      (user-error "Lake executable not found; customize `lean-lake-executable'")))

(defun lean--project-root (&optional directory)
  "Return the root directory of the Lean project containing DIRECTORY."
  (let ((dir (file-name-as-directory (or directory default-directory))))
    (or (locate-dominating-file
         dir
         (lambda (d)
           (or (file-exists-p (expand-file-name "lakefile.lean" d))
               (file-exists-p (expand-file-name "lakefile.toml" d))
               (file-exists-p (expand-file-name "lean-toolchain" d)))))
        dir)))

(defun lean--lake-project-p (root)
  "Return non-nil if ROOT contains a Lake project file."
  (or (file-exists-p (expand-file-name "lakefile.lean" root))
      (file-exists-p (expand-file-name "lakefile.toml" root))))

(defun lean--compile-command (root)
  "Return the shell command to check the current file in project ROOT."
  (let* ((lean (lean-executable))
         (relative (file-relative-name buffer-file-name root)))
    (if (lean--lake-project-p root)
        (format "%s env %s %s"
                (shell-quote-argument (lean-lake-executable))
                (shell-quote-argument lean)
                (shell-quote-argument relative))
      (format "%s %s"
              (shell-quote-argument lean)
              (shell-quote-argument relative)))))

(defconst lean--error-regexp
  "^\\(?:\\(?:error\\|warning\\): \\)?\\([^ \t\n:]+\\.lean\\):\\([0-9]+\\):\\([0-9]+\\): "
  "Regexp matching Lean 4 and Lake diagnostic locations.")

(add-to-list 'compilation-error-regexp-alist-alist
             (list 'lean lean--error-regexp 1 2 3))
(add-to-list 'compilation-error-regexp-alist 'lean)

(defun lean-compile ()
  "Check the current Lean file with Lean and show diagnostics.
Uses `lake env lean' inside a Lake project, and plain `lean' otherwise."
  (interactive)
  (unless buffer-file-name
    (user-error "Buffer is not visiting a file"))
  (when (buffer-modified-p)
    (save-buffer))
  (let* ((root (lean--project-root (file-name-directory buffer-file-name)))
         (default-directory root)
         (command (lean--compile-command root)))
    (compilation-start command 'compilation-mode
                       (lambda (_mode) "*lean-compile*"))))

(defun lean-lake-build ()
  "Run `lake build' in the current Lean project."
  (interactive)
  (let* ((dir (if buffer-file-name
                   (file-name-directory buffer-file-name)
                 default-directory))
         (root (lean--project-root dir)))
    (unless (lean--lake-project-p root)
      (user-error "Not inside a Lake project"))
    (let ((default-directory root)
          (lake (lean-lake-executable)))
      (compilation-start (format "%s --no-ansi build"
                                 (shell-quote-argument lake))
                         'compilation-mode
                         (lambda (_mode) "*lean-build*")))))

;;; Keymap and mode

(defvar lean-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c C-c") #'lean-compile)
    (define-key map (kbd "C-c C-b") #'lean-lake-build)
    (define-key map (kbd "C-c C-\\") #'lean-insert-unicode)
    map)
  "Keymap for `lean-mode'.")

(easy-menu-define lean-mode-menu lean-mode-map
  "Menu for `lean-mode'."
  '("Lean"
    ["Compile file" lean-compile t]
    ["Lake build" lean-lake-build t]
    ["Insert Unicode symbol" lean-insert-unicode t]))

;;;###autoload
(define-derived-mode lean-mode prog-mode "Lean"
  "Major mode for editing Lean 4 source code.

\\{lean-mode-map}"
  :syntax-table lean-mode-syntax-table
  :group 'lean

  ;; Syntax.
  (setq-local syntax-propertize-function #'lean-syntax-propertize)
  (setq-local parse-sexp-ignore-comments t)
  (setq-local open-paren-in-column-0-is-defun-start nil)

  ;; Font-lock.
  (setq-local font-lock-defaults
              `(,lean-font-lock-keywords nil nil nil nil
                (font-lock-syntactic-face-function
                 . lean-font-lock-syntactic-face)))

  ;; Indentation.
  (setq-local indent-line-function #'lean-indent-line)
  (setq-local electric-indent-chars
              (append '(?\) ?\] ?\} ?⟩ ?⦄ ?⟫) electric-indent-chars))

  ;; Comments.
  (setq-local comment-start "-- ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "--+\\s-*")
  (setq-local comment-use-syntax t)
  (setq-local comment-column 40)

  ;; Navigation and Imenu.
  (setq-local beginning-of-defun-function #'lean-beginning-of-defun)
  (setq-local end-of-defun-function #'lean-end-of-defun)
  (setq-local add-log-current-defun-function #'lean-current-defun-name)
  (setq-local imenu-generic-expression
              (list (list nil (lean--imenu-regexp) 1))))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.lean\\'" . lean-mode))

(provide 'lean-mode)
;;; lean-mode.el ends here
