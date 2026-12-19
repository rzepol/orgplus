;; Org settings for the Emacs oracle. Run with `emacs --batch -Q -l config.el`.
;; Match the extended preset with synthetic fixtures and no personal config.
(require 'org)
(require 'org-agenda)
(setq org-enforce-todo-dependencies t
      org-log-into-drawer t
      org-todo-keywords
      '((sequence "NEXT(n/!)" "TODO(t/!)" "WAITING(w/!)" "SOMEDAY(s/!)" "WORKING(p/!)"
                  "DELEGATED(l/!)" "|" "DONE(d/!)" "CANCELLED(c/!)"))
      org-agenda-include-diary nil
      make-backup-files nil
      auto-save-default nil)

(defun oracle-agenda-week (start files)
  "Print the week agenda beginning at START (YYYY-MM-DD) for FILES."
  (setq org-agenda-files files)
  (org-agenda-list nil start 'week)
  (princ (buffer-substring-no-properties (point-min) (point-max))))

(defun oracle-set-todo (line state)
  "Set the headline at LINE of the current buffer to STATE and save."
  (goto-char (point-min))
  (forward-line (1- line))
  ;; A blocked change signals a user-error; the file must then stay unchanged.
  (condition-case nil (org-todo state) (user-error nil))
  (run-hooks 'post-command-hook)
  (save-buffer))

(defun oracle-set-todo-checkboxes (line state)
  "As `oracle-set-todo', with unticked checkboxes blocking too."
  (setq org-enforce-todo-checkbox-dependencies t)
  ;; The option only installs its hook when set through customize
  (add-hook 'org-blocker-hook #'org-block-todo-from-checkboxes)
  (oracle-set-todo line state))

(defun oracle-toggle-ordered (line)
  (goto-char (point-min))
  (forward-line (1- line))
  (org-toggle-ordered-property)
  (save-buffer))

(defun oracle-plan (line type date log note)
  "On the headline at LINE set TYPE (schedule or deadline) to DATE and save.
DATE nil removes it.  LOG is the value for the reschedule/redeadline logging
option; NOTE, when non-nil, is typed into the note buffer."
  (setq org-log-reschedule log org-log-redeadline log)
  (goto-char (point-min))
  (forward-line (1- line))
  (let ((arg (unless date '(4))))
    (if (eq type 'schedule) (org-schedule arg date) (org-deadline arg date)))
  (run-hooks 'post-command-hook)
  (when (get-buffer "*Org Note*")
    (with-current-buffer "*Org Note*"
      (when note (insert note))
      (org-store-log-note)))
  (save-buffer))

;; Match the extended agenda's filter for past events without a TODO state.
(defun oracle-skip-old-non-todo-scheduled ()
  (let* ((subtree-end (save-excursion (org-end-of-subtree t)))
         (scheduled-time (org-get-scheduled-time (point)))
         (todo-state (org-get-todo-state))
         (agenda-date ((lambda (d)
                         (if d (calendar-absolute-from-gregorian d) (org-today)))
                       (bound-and-true-p date))))
    (if (and scheduled-time
             (not todo-state)
             (not (= agenda-date (time-to-days scheduled-time))))
        subtree-end
      nil)))

(defun oracle-agenda-week-log (start files)
  "Like `oracle-agenda-week', in log mode."
  (setq org-agenda-start-with-log-mode t)
  (oracle-agenda-week start files))

(defun oracle-agenda-week-log-state (start files)
  "Like `oracle-agenda-week-log', with state changes listed too."
  (setq org-agenda-log-mode-items '(closed clock state))
  (oracle-agenda-week-log start files))

(defun oracle-agenda-week-skip (start files)
  "Like `oracle-agenda-week', with the past-event filter active."
  (setq org-agenda-skip-function 'oracle-skip-old-non-todo-scheduled)
  (oracle-agenda-week start files))

(defun oracle-agenda-week-holidays (start files)
  "Like `oracle-agenda-week', with holidays shown (no diary file)."
  (setq org-agenda-include-diary t
        diary-file "/nonexistent-diary")
  (oracle-agenda-week start files))

(defun oracle-holidays (from to)
  "Print every default holiday of the years FROM..TO as `YYYY-MM-DD title'."
  (require 'holidays)
  (defvar displayed-month) (defvar displayed-year)
  (let ((y from))
    (while (<= y to)
      (dolist (m '(2 5 8 11))
        (let ((displayed-month m) (displayed-year y))
          (dolist (h (calendar-holiday-list))
            (princ (format "%04d-%02d-%02d %s\n" (nth 2 (car h)) (nth 0 (car h)) (nth 1 (car h)) (cadr h))))))
      (setq y (1+ y)))))

(defun oracle-archive (line)
  "Archive the subtree at LINE of the current buffer; save both files."
  (goto-char (point-min))
  (forward-line (1- line))
  (org-archive-subtree)
  (save-some-buffers t))

(defun oracle-set-property (line name value)
  "Set property NAME of the entry at LINE to VALUE and save."
  (goto-char (point-min))
  (forward-line (1- line))
  (org-set-property name value)
  (save-buffer))

(defun oracle-delete-property (line name)
  (goto-char (point-min))
  (forward-line (1- line))
  (org-delete-property name)
  (save-buffer))

;; --- Document structure -----------------------------------------------

;; Bulk actions: what the agenda's B does, without the agenda. Each line is
;; followed by a marker, and the entries are taken in the order given.
(defun oracle-many (lines fn)
  (let ((markers (mapcar (lambda (l)
                           (goto-char (point-min))
                           (forward-line (1- l))
                           (point-marker))
                         lines)))
    (dolist (m markers)
      (goto-char m)
      (condition-case nil (funcall fn) (user-error nil))
      (run-hooks 'post-command-hook))
    (save-some-buffers t)))

(defun oracle-todo-many (lines state)
  (oracle-many lines (lambda () (org-todo state))))

(defun oracle-archive-many (lines)
  (oracle-many lines (lambda () (org-archive-subtree))))

(defun oracle-schedule-many (lines date)
  (oracle-many lines (lambda () (if date (org-schedule nil date) (org-schedule '(4))))))

(defun oracle-deadline-many (lines date)
  (oracle-many lines (lambda () (if date (org-deadline nil date) (org-deadline '(4))))))

(defun oracle-tag-many (lines tag on)
  (oracle-many lines (lambda () (org-toggle-tag tag (if on 'on 'off)))))

(defun oracle-refile-many (lines file headline)
  "Refile the entries on LINES under HEADLINE of FILE (to its top level when nil)."
  (oracle-many lines
               (lambda ()
                 (let ((pos (when headline
                              (with-current-buffer (find-file-noselect file)
                                (org-find-exact-headline-in-buffer headline nil t)))))
                   (org-refile nil nil (list headline file nil pos))))))

(defun oracle-refile-copy (line file headline)
  "Copy the entry on LINE under HEADLINE of FILE (to its top level when nil)."
  (oracle-goto line)
  (let ((pos (when headline
               (with-current-buffer (find-file-noselect file)
                 (org-find-exact-headline-in-buffer headline nil t))))
        (org-refile-keep t))
    (org-refile nil nil (list headline file nil pos)))
  (save-some-buffers t))

(defun oracle-footnote-new (line col)
  "A new footnote with point COL characters into LINE.  Print the buffer."
  (oracle-goto line)
  (forward-char col)
  (org-footnote-new)
  (princ (buffer-string)))

(defun oracle-goto (line)
  (goto-char (point-min))
  (forward-line (1- line)))

(defun oracle-paste (from n to arg)
  "Copy N subtrees at line FROM, then paste with point at the start of line
TO and prefix ARG.  Print the buffer."
  (oracle-goto from)
  (org-copy-subtree n)
  (oracle-goto to)
  (org-paste-subtree arg)
  (princ (buffer-string)))

(defun oracle-cut-paste (from n to arg)
  "Like `oracle-paste', cutting; TO is a line of the buffer after the cut."
  (oracle-goto from)
  (org-cut-subtree n)
  (oracle-goto to)
  (org-paste-subtree arg)
  (princ (buffer-string)))

(defun oracle-sort-entries (line type &optional property)
  (oracle-goto line)
  (org-sort-entries nil type nil nil property)
  (princ (buffer-string)))

(defun oracle-sort-list (line type)
  (oracle-goto line)
  (org-sort-list nil type)
  (princ (buffer-string)))

(defun oracle-cycle-bullet (line times)
  (oracle-goto line)
  (dotimes (_ times) (org-cycle-list-bullet))
  (princ (buffer-string)))

(defun oracle-num (&optional max-level skip-tags skip-commented skip-unnumbered skip-footnotes)
  "Print `LINE NUMBERING' for every heading that `org-num-mode' numbers."
  (require 'org-num)
  (require 'org-inlinetask)
  (setq org-num-max-level max-level
        org-num-skip-tags skip-tags
        org-num-skip-commented skip-commented
        org-num-skip-unnumbered skip-unnumbered
        org-num-skip-footnotes skip-footnotes)
  (org-num-mode 1)
  (dolist (o (sort (copy-sequence org-num--overlays)
                   (lambda (a b) (< (overlay-start a) (overlay-start b)))))
    (let ((text (overlay-get o 'after-string)))
      (when (and text (not (string= text "")))
        (princ (format "%d %s\n" (line-number-at-pos (overlay-start o))
                       (substring-no-properties text)))))))

(defun oracle-agenda-and-todos (files)
  "Print the built-in `n' agenda command (agenda, then all TODOs) for FILES."
  (setq org-agenda-files files)
  (org-agenda nil "n")
  (princ (buffer-substring-no-properties (point-min) (point-max))))

(defun oracle-table (line col form)
  "With point at LINE and COL characters into it, evaluate FORM (a table
command) and print the buffer and where point ended up."
  (require 'org-table)
  (oracle-goto line)
  (forward-char col)
  (eval form t)
  (princ (buffer-string))
  (princ (format "POINT %d %d\n" (line-number-at-pos) (if (org-at-table-hline-p) 0 (org-table-current-column)))))

(defun oracle-table-recalc ()
  "Recalculate the first table of the buffer and print the buffer."
  (require 'org-table)
  (goto-char (point-min))
  (re-search-forward "^[ \t]*|")
  (org-table-recalculate 'all)
  (princ (buffer-string)))

(defun oracle-read-dates (inputs)
  "For each of INPUTS print what the date prompt makes of it, with the end
time when one was given."
  (require 'org)
  (dolist (input inputs)
    (let* ((org-end-time-was-given nil)
           (org-time-was-given nil)
           (result (condition-case err (org-read-date t nil input) (error (format "ERROR %s" err)))))
      (princ (format "%s\t%s\t%s\n" input result (or org-end-time-was-given ""))))))

(defun oracle-agenda-date-shift (start files title days)
  "In the agenda week of START, move the date of the line with TITLE by DAYS."
  (setq org-agenda-files files)
  (org-agenda-list nil start 'week)
  (goto-char (point-min))
  (search-forward title)
  (if (> days 0) (org-agenda-date-later days) (org-agenda-date-earlier (- days)))
  (save-some-buffers t))

(defun oracle-lines (first last form)
  "With the lines FIRST to LAST selected (one line: just point there),
evaluate FORM and print the buffer."
  (require 'org)
  (oracle-goto first)
  (when (> last first)
    (set-mark (point))
    (oracle-goto last)
    (end-of-line)
    (activate-mark))
  (eval form t)
  (princ (buffer-string)))

(defun oracle-capture-fill (template initial)
  "TEMPLATE filled as a capture started with the text INITIAL selected."
  (require 'org-capture)
  (org-capture-put :initial initial)
  (princ (org-capture-fill-template template)))

(defun oracle-dblocks ()
  "Update every dynamic block of the buffer and print the buffer."
  (require 'org-clock)
  (require 'org-colview)
  (org-update-all-dblocks)
  (princ (buffer-string)))

(defun oracle-habit-graphs (current)
  "For each habit of the buffer print title, graph, colours and urgency.
CURRENT is the day taken as today, as `YYYY-MM-DD 12:00'."
  (require 'org-habit)
  (let ((now (org-time-string-to-time current)))
    (org-map-entries
     (lambda ()
       (when (org-is-habit-p)
         (let* ((habit (org-habit-parse-todo))
                (graph (org-habit-build-graph
                        habit
                        (time-subtract now (days-to-time org-habit-preceding-days))
                        now
                        (time-add now (days-to-time org-habit-following-days))))
                (i 0) (faces ""))
           (while (< i (1- (length graph)))
             (setq faces (concat faces
                                 (pcase (get-text-property i 'face graph)
                                   ('org-habit-clear-face "c") ('org-habit-clear-future-face "C")
                                   ('org-habit-ready-face "r") ('org-habit-ready-future-face "R")
                                   ('org-habit-alert-face "a") ('org-habit-alert-future-face "A")
                                   ('org-habit-overdue-face "o") ('org-habit-overdue-future-face "O")
                                   (_ "?"))))
             (setq i (1+ i)))
           (princ (format "%s|%s|%s|%d\n" (nth 4 (org-heading-components))
                          (substring graph 0 (1- (length graph))) faces
                          (org-habit-get-urgency habit now)))))))))

(defun oracle-agenda-week-habits (start files)
  "Like `oracle-agenda-week', with habits."
  (require 'org-habit)
  (oracle-agenda-week start files))

(defun oracle-babel ()
  "Evaluate every source block of the buffer and print the buffer."
  (require 'ob)
  (org-babel-do-load-languages
   'org-babel-load-languages
   '((emacs-lisp . t) (shell . t) (python . t) (lua . t) (ruby . t) (perl . t)
     (js . t) (awk . t) (sed . t) (sqlite . t) (org . t)))
  (setq org-confirm-babel-evaluate nil
        org-babel-python-command "python3"
        python-indent-guess-indent-offset-verbose nil)
  (org-babel-execute-buffer)
  (princ (buffer-string)))

(defun oracle-export (backend &optional line)
  "Print the body of the buffer exported with BACKEND (a string).
With LINE, export only the entry on that line."
  (require 'ox-html)
  (require 'ox-md)
  (require 'ox-latex)
  (require 'ox-ascii)
  (require 'ob-shell)
  (setq org-confirm-babel-evaluate nil
        org-export-with-author nil
        ;; a picture on the web is not fetched
        org-resource-download-policy nil)
  (when line
    (goto-char (point-min))
    (forward-line (1- line)))
  (princ (org-export-as (intern backend) (and line t) nil t)))

(defun oracle-export-document (backend)
  "Print the whole document the buffer exports to with BACKEND (a string)."
  (require 'ox-latex)
  (require 'ox-ascii)
  (setq org-export-with-author nil)
  (princ (org-export-as (intern backend) nil nil nil)))
