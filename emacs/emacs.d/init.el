;;; init.el -*- lexical-binding: t -*-
(setq startup-time (current-time))

;;; Not into this directory: it is a git worktree, and test runs fail when
;;; it changes. Not in early-init.el: the batch tests' (load "init.el")
;;; never reads it.
(when (and (fboundp 'startup-redirect-eln-cache)
           (native-comp-available-p))
  (startup-redirect-eln-cache
   (expand-file-name "emacs/eln-cache/"
                     (or (getenv "XDG_CACHE_HOME") "~/.cache/"))))

;;; Silencing via warning-suppress-types would hide every warning of
;;; type emacs, and with-eval-after-load runs too late because
;;; system-sleep.el enables itself at load time.
(unless (or (featurep 'ns) (featurep 'w32) (featurep 'dbusbind))
  (advice-add 'system-sleep-enable :override #'ignore))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Packages
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;;; Attempts to allow elpa.gnu.org to be contacted from macOS
;;; https://emacs.stackexchange.com/questions/68288/error-retrieving-https-elpa-gnu-org-packages-archive-contents
(when (and (equal emacs-version "27.2")
           (eql system-type 'darwin))
  (setq gnutls-algorithm-priority "NORMAL:-VERS-TLS1.3"))

(when (< emacs-major-version 27)
  (display-warning :warning "Please upgrade your emacs version to at least 27.1")
  (package-initialize))

(require 'package)

(add-to-list 'package-archives
             '("melpa-stable" . "https://stable.melpa.org/packages/")
             t)
;; (add-to-list 'package-archives
;;              '("melpa" . "https://melpa.org/packages/")
;;              t)
;; (add-to-list 'package-archives
;;              '("marmalade" . "https://marmalade-repo.org/packages/")
;;              t)
;; (add-to-list 'package-archives
;;              '("org" . "https://orgmode.org/elpa/")
;;              t)

(autoload 'package-pinned-packages "package")

(load "eglot")

(setq required-packages '(
                          (ag . "melpa-stable")
                          (bats-mode . "melpa")
                          (better-defaults . "melpa-stable")
                          (cider . "melpa-stable")
                          (clojure-mode . "melpa-stable")
                          (expand-region . "melpa-stable")
                          (ido-completing-read+ . "melpa-stable")
                          (ido-ubiquitous . "melpa-stable")
                          (ido-vertical-mode . "melpa-stable")
                          (magit . "melpa-stable")
                          (markdown-mode . "melpa-stable")
                          (paredit . "melpa-stable")
                          (projectile . "melpa-stable")
                          (smex . "melpa-stable")
                          (yaml-mode . "melpa-stable")
                          ))

(defun install-required-packages ()
  (interactive)
  (mapc (lambda (package)
          (message "%s" (car package))
          (package-install (car package)))
        required-packages))

;;; Force us to be explicit about killing emacs
(global-unset-key (kbd "C-x C-c"))

;;; We never want to send mail from emacs
(global-unset-key (kbd "C-x m"))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Functions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun header-comment (comment)
  "Insert a header COMMENT

A header comment is a line of comment characters fill-column
long, a line of 3 comment characters followed by a space then
COMMENT, and a line of comment characters fill-column long
again."
  (interactive "sComment: ")
  (let* ((comment-char (string-to-char comment-start))
         (wrapper (make-string fill-column comment-char))
         (comment-line (format "%s %s"
                               (make-string 3 comment-char)
                               comment)))
    (insert wrapper "\n" comment-line "\n" wrapper)))

(defun pbcopy-refilled-copy-refilled-from-temp-buffer ()
  (let ((text (buffer-substring-no-properties (region-beginning)
                                              (region-end))))
    (with-temp-buffer
      (insert text)
      (fill-paragraph)
      (let ((text (buffer-substring-no-properties (point-min)
                                                  (point-max))))
        (if (shell-command-on-region (point-min) (point-max) "pbcopy")
            (message "Sent to clipboard: %s" text)
          (error "Failed to send to clipobard: %s" text))))))

(defun pbcopy-refilled ()
  (interactive)
  (if (region-active-p)
      (pbcopy-refilled-copy-refilled-from-temp-buffer)
    (error "pbcopy-refilled must have an active region")))

(defun pbcopy-unfilled-copy-from-temp-buffer
    ()
  (let ((text (buffer-substring-no-properties (region-beginning)
                                              (region-end))))
    (with-temp-buffer
      (insert text)
      (mark-whole-buffer)
      (unfill-paragraph t)
      (let ((text (buffer-substring-no-properties (point-min)
                                                  (point-max))))
        (if (shell-command-on-region (point-min) (point-max) "pbcopy")
            (message "Sent to clipboard: %s" text)
          (error "Failed to send to clipobard: %s" text))))))

(defun pbcopy-unfilled
    ()
  (interactive)
  (when (not (region-active-p))
    (error "pbcopy-unfilled must have an active region"))
  (pbcopy-unfilled-copy-from-temp-buffer))

(defun edit-init-file ()
  (interactive)
  (find-file (concat user-emacs-directory "init.el")))

(defun ide--xdg-extension-directory-name
    ()
  (format "%s/timvisher/ide/emacs"
          (or (getenv "XDG_CONFIG_HOME")
              "~/.config")))

(defun ide--system-extension-theme-directory-name
    ()
  (concat (ide--xdg-extension-directory-name)
          "/"
          system-name
          "/themes"))

(defun ide--system-extension-file-name ()
  (concat (ide--xdg-extension-directory-name)
          "/"
          system-name
          ".el"))

(defun ide-edit-system-extension-file ()
  (interactive)
  (find-file (ide--system-extension-file-name)))

(defun prefix-arg
    (count)
  (expt 4 count))

(autoload 'magit-toplevel "magit-git")
(autoload 'magit-get "magit-git")
(autoload 'magit-process-file "magit-process")

(defun ide-frame-bounce-todo
    ()
  (interactive)
  ;; create the todo frame if it doesn't exist
  (unless (boundp '-ide-frame-bounce-todo-frame)
    (setq -ide-frame-bounce-todo-frame (make-frame)))
  (unless (boundp '-ide-frame-bounce-special-frames)
    (setq -ide-frame-bounce-special-frames '()))
  (add-to-list '-ide-frame-bounce-special-frames
               -ide-frame-bounce-todo-frame)
  (if (not (eq (tty-top-frame) -ide-frame-bounce-todo-frame))
      ;; raise the proper frame
      (progn
        (unless (memq (tty-top-frame) -ide-frame-bounce-special-frames)
          (setq -ide-frame-bounce-prior-frame (tty-top-frame)))
        (raise-frame -ide-frame-bounce-todo-frame)
        (let ((todo-file (format "%s/%s"
                                 (or (magit-toplevel)
                                     (file-name-directory
                                      (buffer-file-name)))
                                 "todo.org")))
          (find-file todo-file))
        (delete-other-windows))
    ;; go back to the other one
    (raise-frame -ide-frame-bounce-prior-frame)))
(define-obsolete-function-alias 'todo-frame-bounce 'ide-frame-bounce-todo "2019-11-11 09:05")

(global-set-key (kbd "<f5>") 'ide-frame-bounce-todo)

(defun github-parse-remote-url
    (remote-url)
  "Returns an alist of user and repo"
  (when (stringp remote-url)
    (save-match-data
      (unless
          (string-match
           (concat "^"
                   ;; All the prefixes we know about
                   "\\(?:git@github.com:"
                   "\\|https://github.com/"
                   "\\|git://github.com/\\)"

                   "\\([-A-Za-z0-9_]+\\)"
                   "/"
                   "\\([-A-Za-z0-9_.]+\\)"
                   "\\(?:.git\\)?")
           remote-url)
        (error (format "%s is not on github.com" (buffer-file-name))))
      (append (list (list 'user (match-string-no-properties 1 remote-url)))
              (list (list 'repo
                          (match-string-no-properties 2 remote-url)))))))

(defun source-link--get-line-range ()
  "Get the line range for the current point or region.
Returns a plist with :start-line and :end-line."
  (let ((start-line (line-number-at-pos (if (use-region-p)
                                           (region-beginning)
                                         (point))))
        (end-line (line-number-at-pos (if (use-region-p)
                                         (region-end)
                                       (point)))))
    (list :start-line start-line :end-line end-line)))

(defun github-browse-file-url
    ()
  (interactive)
  (let* ((file-path (magit-file-relative-name))
         (remote-url (magit-get "remote" (magit-get-remote) "url"))
         (parsed (github-parse-remote-url remote-url))
         (user (car (alist-get 'user parsed)))
         (repo (car (alist-get 'repo parsed)))
         (commit-hash (magit-rev-parse "HEAD"))
         ;; https://github.com/<user>/<repo>/blob/<commit shash>/<file path>
         (file-url (format "https://github.com/%s/%s/blob/%s/%s"
                           user
                           repo
                           commit-hash
                           file-path)))
    (message
     "%s"
     (url-encode-url file-url))))

(defun github-source-link--push-sha-or-error
    ()
  "Return the sha that @{push} points at, or signal a helpful error."
  (or (magit-rev-parse "@{push}")
      (error (concat "No @{push} for current branch. "
                     "Set an upstream first "
                     "(e.g., git push -u <remote> <branch>)."))))

(defun github-source-link--push-branch-name-or-error
    ()
  "Return @{push}'s remote-side short name (with the remote prefix stripped)."
  (let ((push-branch (magit-get-push-branch)))
    (unless push-branch
      (error "No push branch configured for the current branch"))
    (replace-regexp-in-string "\\`[^/]+/" "" push-branch)))

(defun github-source-link--require-clean-vs-push
    (path)
  "Error if PATH differs between @{push} and the working tree.
Folds in committed-but-unpublished changes and uncommitted edits in one check."
  (unless (magit-git-success "diff" "--quiet" "@{push}" "--" path)
    (error "%s has unpublished changes vs @{push}" path)))

(defun github-source-link--require-ancestor-of-push
    (rev)
  "Error unless REV is reachable from @{push}."
  (unless (magit-git-success "merge-base" "--is-ancestor" rev "@{push}")
    (error "%s is not reachable from @{push} — push it first" rev)))

(defun github-source-link--gh-verify
    (user repo sha)
  "Error unless SHA is accessible at github.com/USER/REPO via authenticated gh."
  (unless (zerop (call-process "gh" nil nil nil
                               "-R" (format "%s/%s" user repo)
                               "api" "--silent"
                               (format "repos/%s/%s/commits/%s"
                                       user repo sha)))
    (error (concat "gh api could not reach %s/%s @ %s "
                   "(commit unpublished, gh unauthenticated, "
                   "or network unreachable)")
           user repo sha)))

(defun github-source-link-string
    (arg)
  (let* ((diff-path (or (magit-file-relative-name) "."))
         (remote-url (or (magit-get "remote" (magit-get-push-remote) "url")
                         (magit-get "remote" (magit-get-remote) "url")))
         (user (github-url-to-user-name remote-url))
         (repo (github-url-to-repo-name remote-url))
         (link-sha (cond
                    (magit-buffer-revision
                     (github-source-link--require-ancestor-of-push
                      magit-buffer-revision)
                     (magit-rev-parse magit-buffer-revision))
                    (t
                     (github-source-link--require-clean-vs-push diff-path)
                     (github-source-link--push-sha-or-error))))
         (rev-segment (if (prefix-arg-count-p arg 1)
                          (github-source-link--push-branch-name-or-error)
                        link-sha))
         (line-range (source-link--get-line-range))
         (starting-line (plist-get line-range :start-line))
         (ending-line (plist-get line-range :end-line))
         (link (if (or (string-suffix-p ".md" (magit-file-relative-name))
                       (= 1 starting-line ending-line)
                       dired-directory)
                   (format "https://github.com/%s/%s/blob/%s/%s"
                           user
                           repo
                           rev-segment
                           (magit-file-relative-name))
                 (format "https://github.com/%s/%s/blob/%s/%s#L%d%s"
                         user
                         repo
                         rev-segment
                         (magit-file-relative-name)
                         starting-line
                         (if (/= starting-line ending-line)
                             (format "-L%d" ending-line)
                           "")))))
    (github-source-link--gh-verify user repo link-sha)
    (url-encode-url link)))

(defun github-source-link
    (arg)
  "Displays a link to the currently highlighted source code in github.

The link defaults to the @{push} commit, so it's stable and known to
exist on the remote.  Errors if the file has unpublished changes vs
@{push} or if authenticated gh can't reach the commit on github.com.

With a single prefix arg, the link uses the @{push} branch's
remote-side name rather than the commit hash."
  (interactive "p")
  (let* ((encoded-link (github-source-link-string arg)))
    (kill-new encoded-link)
    (message "Saved %s to the kill ring"
             encoded-link)))

(defun github-parse-remote-and-branch
    (remote-and-branch-str)
  (when (stringp remote-and-branch-str)
    (save-match-data
      (string-match "\\(.+?\\)/\\(.+\\)" remote-and-branch-str)
      (list
       (list 'remote
             (match-string-no-properties 1 remote-and-branch-str))
       (list 'branch
             (match-string-no-properties 2 remote-and-branch-str))))))

(defun github-url-to-repo-name
    (github-url)
  (when (stringp github-url)
    (string-replace
     ".git"
     ""
     (car (alist-get 'repo (github-parse-remote-url github-url))))))

(defun github-url-to-user-name
    (github-url)
  (car (alist-get 'user (github-parse-remote-url github-url))))

(defun github-branch-to-remote-name
    (branch)
  (car (alist-get 'remote (github-parse-remote-and-branch branch))))

(defun github-branch-to-branch-name
    (branch)
  (car (alist-get 'branch (github-parse-remote-and-branch branch))))

(defun ide--prefix-arg-count
    (prefix-arg)
  (let ((c (log prefix-arg 4)))
    (if (not (= (truncate c) c))
        (error "%d not a power of 4" prefix-arg)
      (truncate c))))

(defun ide--prefix-
    (prefix-arg count)
  "Subtract COUNT prefixes from prefix-arg

Errors if prefix-arg is not a power of 4 or if there aren't
enough prefix args to subtract."
  (let ((arg-count (ide--prefix-arg-count prefix-arg)))
    (when (< arg-count count)
      (error "Not enough prefix args (%d) to subtract %d"
             arg-count
             count))
    (expt 4 (- arg-count count))))

(defun ide--prefix-arg-count-p
    (prefix-arg count)
  "Predicate returns true if raw PREFIX-ARG matches COUNT"
  (and prefix-arg
       (= count (ide--prefix-arg-count prefix-arg))))

(defalias 'prefix-arg-count-p 'ide--prefix-arg-count-p)
(make-obsolete 'prefix-arg-count-p 'ide--prefix-arg-count-p "2019-04-24T12:42:23")

(defun github-compare
    (arg)
  "Displays a github comparison link based on context.

When called from a file in a git project, it will find github
user associated with the current push branch and the github user
associated with the current upstream branch and display a link
comparing the two branches with the forks correctly
configured (like
https://github.com/<user>/<repo>/compare/master...timvisher:master?expand=1).

When called with an active commit range in any magit buffer, it
will display a compare link based on the current push branch's
fork and branch (like
https://github.com/<user>/<repo>/compare/88147f03..80873a45?expand=1),
assuming that the commits have all been pushed.

Any other context has undefined behavior."
  (interactive "p")
  (let* ((base-remote (github-branch-to-remote-name
                       (magit-get-upstream-branch)))
         (base-branch (github-branch-to-branch-name
                       (magit-get-upstream-branch)))
         (base-remote-url (magit-get "remote" base-remote "url"))
         (project-name (github-url-to-repo-name base-remote-url))
         (base-user (github-url-to-user-name base-remote-url))
         (our-remote-url (magit-get "remote"
                                    (github-branch-to-remote-name
                                     (magit-get-push-branch))
                                    "url"))
         (our-user (github-url-to-user-name our-remote-url))
         (our-branch (github-branch-to-branch-name
                      (magit-get-push-branch)))
         (maybe-range (let ((maybe-range (magit-diff--dwim)))
                        (if (and (stringp maybe-range)
                                 (not (string-suffix-p ".." maybe-range)))
                            maybe-range)))
         (comparison-component (if (stringp maybe-range)
                                   maybe-range
                                 (format
                                  ;; Base Branch like: master
                                  (concat "%s..."
                                          ;; Our github user like:
                                          ;; timvisher
                                          "%s:"
                                          ;; Our branch like:
                                          ;; feature/support-sierra
                                          "%s")
                                  base-branch
                                  our-user
                                  our-branch)))
         (compare-link (format
                        (concat "https://github.com/"
                                ;; Base User like: RJMetrics
                                "%s/"
                                ;; Project name like: boxcutter
                                "%s/"
                                "compare/"
                                ;; Comparison component like:
                                ;; 12341234...134124 or
                                ;; master...timvisher/feature/support-sierra
                                "%s?expand=1")
                        (if (stringp maybe-range)
                            our-user
                          base-user)
                        project-name
                        comparison-component)))

    ;; like https://github.com/RJMetrics/boxcutter/compare/master...timvisher:feature/support-sierra?expand=1
    (kill-new compare-link)
    (message "Saved %s to the kill ring" compare-link)
    (when (ide--prefix-arg-count-p arg 1)
      (browse-url compare-link))))

(defun github-commit-link
    (arg)
  (interactive "p")
  (let* ((remote-name (github-branch-to-remote-name
                       (or (magit-get-push-branch)
                           (magit-get-current-branch))))
         (remote-url (magit-get "remote" remote-name "url"))
         (project-name (github-url-to-repo-name remote-url))
         (github-user (github-url-to-user-name remote-url))
         (commit-hash (magit-rev-parse
                       (or (magit-branch-or-commit-at-point)
                           "HEAD")))
         (commit-link (format
                       (concat "https://github.com/"
                               ;; Push remote like: timvisher
                               "%s/"
                               ;; Push project like: ide
                               "%s/"
                               "commit/"
                               ;; commit hash like: b9b11cc
                               "%s")
                       github-user
                       project-name
                       commit-hash)))
    (if (not commit-hash)
        (error "No commit at point!")
      (progn
        ;; like: https://github.com/<user>/<repo>/commit/<commit hash>
        (kill-new commit-link)
        (message "Saved %s to the kill ring" commit-link)
        (when (ide--prefix-arg-count-p arg 1)
          (browse-url commit-link))))))

(defun github-add-my-public (github-username)
  (interactive "sGitHub username: ")
  (let ((remote-url (magit-get "remote" (magit-get-remote "master") "url")))
    (save-match-data
      (string-match
       (concat
        ;; protocol
        "\\(?:https://\\|git@\\)"
        ;; host
        "github.com[:/]"
        ;; user
        "\\([-A-Za-z0-9_]+\\)"
        "/"
        ;; repo
        "\\([-A-Za-z0-9_]+\\)"
        ".git")
       remote-url)
      (let ((repo (match-string-no-properties 2 remote-url)))
        (magit-remote-add
         "public"
         ;; FIXME cache github-username or allow it to be configured per
         ;; host
         (format "git@github.com:%s/%s.git" github-username repo))))))

;;; Stefan Monnier <foo at acm.org>. It is the opposite of fill-paragraph
;;; https://www.emacswiki.org/emacs/UnfillParagraph
(defun unfill-paragraph (&optional region)
  "Takes a multi-line paragraph and makes it into a single line of text."
  (interactive (progn (barf-if-buffer-read-only) '(t)))
  (let ((fill-column (point-max))
        ;; This would override `fill-column' if it's an integer.
        (emacs-lisp-docstring-fill-column t))
    (fill-paragraph nil region)))

(global-set-key (kbd "M-Q") 'unfill-paragraph)

(defun zap-up-to-char-reverse
    (char)
  (interactive "cZap up to char (reverse): ")
  (zap-up-to-char -1 char))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Keys
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(global-set-key (kbd "C-c i") 'edit-init-file)

(global-set-key (kbd "M-x") 'smex)

(global-set-key (kbd "C-c y") 'bury-buffer)

(global-set-key (kbd "C-c g") 'magit-status)

(global-set-key (kbd "C-h") 'backward-delete-char-untabify)

(global-set-key (kbd "C-c k") 'kill-whole-line)

(global-set-key (kbd "C-c r =") 'er/expand-region)
(autoload 'er/mark-inside-quotes "expand-region")
(global-set-key (kbd "C-c r i \"") 'er/mark-inside-quotes)
(global-set-key (kbd "C-c r i '") 'er/mark-inside-quotes)
(autoload 'er/mark-outside-quotes "expand-region")
(global-set-key (kbd "C-c r a \"") 'er/mark-outside-quotes)
(global-set-key (kbd "C-c r a '") 'er/mark-outside-quotes)
(autoload 'er/mark-inside-pairs "expand-region")
(global-set-key (kbd "C-c r i p") 'er/mark-inside-pairs)
(autoload 'er/mark-outside-pairs "expand-region")
(global-set-key (kbd "C-c r o p") 'er/mark-outside-pairs)

(global-set-key (kbd "C-c C-j") 'imenu)

(global-set-key (kbd "M-Z") 'zap-up-to-char-reverse)

(eval-after-load 'projectile
  '(progn
     (define-key projectile-mode-map (kbd "C-c p") 'projectile-command-map)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Aliases
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defalias 'yes-or-no-p 'y-or-n-p)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Hooks
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(add-hook 'emacs-lisp-mode-hook 'enable-paredit-mode)

(add-hook 'prog-mode-hook 'hs-minor-mode)

(add-hook 'prog-mode-hook 'fixme-mode)

(add-hook 'emacs-lisp-mode-hook 'eldoc-mode)

(defun timvisher-disable-gfm-electric-backquote ()
  "Disable gfm-mode's electric backquote.
A text-expander snippet handles ``` insertion in a way I prefer
over the code-block language minibuffer prompt."
  (setq-local markdown-gfm-use-electric-backquote nil))

(add-hook 'gfm-mode-hook 'timvisher-disable-gfm-electric-backquote)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Display
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

;; Kept on Emacs 32, which sizes terminal Emoji sequences itself: the
;; presentation mode still fixes bare color-only symbols such as 🌩,
;; and it composes through the width mode's composition function.
(timvisher-tty-grapheme-width-mode 1)
(timvisher-tty-emoji-presentation-mode 1)

;; Scoped by platform, not by a <system-name>.el host file: workspace
;; host names vary. Not by pbcopy either: a pbcopy shim (workspaces get one)
;; doesn't make a native clipboard, so a pbcopy on PATH doesn't mean macOS.
(defun ide-no-native-clipboard-p ()
  "Non-nil where Emacs has no native clipboard (Linux with no display)."
  (not (or (eq system-type 'darwin)
           (getenv "DISPLAY")
           (getenv "WAYLAND_DISPLAY"))))

;; Through tmux's passthrough rather than as plain OSC 52: with no native
;; clipboard, tmux has set-clipboard off, so it would drop a plain one.
(defun ide-tty-clipboard--osc-52 (text frame)
  "Send TEXT to FRAME's terminal clipboard by OSC 52."
  (when (and (frame-live-p frame) (eq t (framep frame)))
    (let ((osc (format "\e]52;c;%s\a"
                       (base64-encode-string
                        (encode-coding-string text 'utf-8-unix) t))))
      (send-string-to-terminal
       (if (getenv "TMUX" frame)
           (concat "\ePtmux;" (string-replace "\e" "\e\e" osc) "\e\\")
         osc)
       (frame-terminal frame)))))

;; Only kills made by a command: this-command is nil in timers, process
;; filters and emacsclient --eval, which is how packages and agents call
;; kill-new. Exit 4 (from i-s-e's workspace pbcopy shim) is never resent
;; by OSC 52: the copy may have landed, and one copy must not go both
;; ways. Not getSelection: mosh can't answer an OSC 52 query.
(defun ide-pbcopy-cut (text)
  "Copy TEXT with pbcopy asynchronously, or by OSC 52 when it can't.
Returns pbcopy's process, if one was started."
  (when this-command
    (let ((frame (selected-frame))
          (pbcopy (executable-find "pbcopy")))
      (if (not pbcopy)
          (progn (ide-tty-clipboard--osc-52 text frame) nil)
        (let ((proc (make-process
                     :name "ide-pbcopy"
                     :command (list pbcopy)
                     :connection-type 'pipe
                     :coding 'utf-8-unix
                     :noquery t
                     :stderr (get-buffer-create " *ide-pbcopy*")
                     :sentinel
                     (lambda (p _event)
                       (when (memq (process-status p) '(exit signal))
                         (pcase (process-exit-status p)
                           (0 nil)
                           (4 (message "clipboard: copy not confirmed; not resent"))
                           (_ (ide-tty-clipboard--osc-52 text frame))))))))
          (process-send-string proc text)
          (process-send-eof proc)
          proc)))))

(when (ide-no-native-clipboard-p)
  (setq interprogram-cut-function #'ide-pbcopy-cut))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; dired-x
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(require 'dired-x)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; clojure-mode
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun add-compojure-forms-to-clojure-dedenting ()
  (put-clojure-indent 'context 2)
  (put-clojure-indent 'ANY 2)
  (put-clojure-indent 'PUT 2)
  (put-clojure-indent 'GET 2)
  (put-clojure-indent 'POST 2)
  (put-clojure-indent 'DELETE 2)
  (put-clojure-indent 'PATCH 2))

(eval-after-load 'clojure-mode
  '(progn
     (add-hook 'clojure-mode-hook
               'add-compojure-forms-to-clojure-dedenting)
     (add-hook 'clojure-mode-hook 'enable-paredit-mode)
     (add-hook 'clojure-mode-hook 'eldoc-mode)
     (add-hook 'clojure-mode-hook 'whitespace-mode)))

(eval-after-load 'cider
  '(progn
     (add-hook 'cider-repl-mode-hook 'enable-paredit-mode)
     (add-hook 'cider-repl-mode-hook 'eldoc-mode)))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; paredit
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defun fix-paredit-keys ()
  (define-key
    paredit-mode-map
    (kbd "M-)")
    'paredit-forward-slurp-sexp))

(eval-after-load 'paredit
  '(fix-paredit-keys))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; org
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(require 'org-tempo)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; magit
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar ide-magit-auto-status
  t
  "Whether or not to automatically open a magit-status buffer on startup")

(load (expand-file-name "timvisher-magit-push-hooks" user-emacs-directory) nil t)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Customize
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(put 'narrow-to-region 'disabled nil)

(custom-set-variables
 ;; custom-set-variables was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 '(Man-sed-command "gsed")
 '(auto-hscroll-mode 'current-line)
 '(cider-repl-use-pretty-printing t)
 '(cider-request-dispatch 'static)
 '(cider-test-defining-forms '("deftest" "defspec" "defn"))
 '(clojure-defun-indents '(fact facts for-all))
 '(coffee-tab-width 2)
 '(column-number-mode t)
 '(delete-selection-mode t)
 '(dired-dwim-target t)
 '(dired-recursive-copies 'always)
 '(erc-autojoin-timing 'ident)
 '(erc-server "irc.libera.chat")
 '(fill-column 74)
 '(global-auto-revert-mode t)
 '(global-hl-line-mode t)
 '(global-whitespace-mode nil)
 '(hippie-expand-try-functions-list
   '(try-complete-file-name-partially try-complete-file-name
                                      try-expand-all-abbrevs
                                      try-expand-dabbrev
                                      try-expand-dabbrev-all-buffers
                                      try-expand-dabbrev-from-kill
                                      try-complete-lisp-symbol-partially
                                      try-complete-lisp-symbol))
 '(ido-ubiquitous-mode t)
 '(ido-vertical-mode t)
 '(indent-tabs-mode nil)
 '(inhibit-startup-screen t)
 '(js-indent-level 2)
 '(langtool-http-server-host "localhost")
 '(langtool-http-server-port 8081)
 '(magit-branch-prefer-remote-upstream '("master" "main"))
 '(magit-diff-refine-hunk t)
 '(magit-process-connection-type nil)
 '(nrepl-use-ssh-fallback-for-remote-hosts t)
 '(org-adapt-indentation t)
 '(org-babel-clojure-backend 'cider)
 '(org-babel-load-languages '((emacs-lisp . t) (shell . t) (clojure . t)))
 '(org-export-backends '(ascii html latex md odt confluence gfm))
 '(org-export-copy-to-kill-ring 'if-interactive)
 '(org-export-initial-scope 'subtree)
 '(org-export-with-section-numbers nil)
 '(org-export-with-tags nil)
 '(org-export-with-toc nil)
 '(org-export-with-todo-keywords nil)
 '(org-html-postamble nil)
 '(org-html-style-default
   "<style>\12  #content { max-width: 60em; margin: auto; }\12  .title  { text-align: center;\12             margin-bottom: .2em; }\12  .subtitle { text-align: center;\12              font-size: medium;\12              font-weight: bold;\12              margin-top:0; }\12  .todo   { font-family: monospace; color: red; }\12  .done   { font-family: monospace; color: green; }\12  .priority { font-family: monospace; color: orange; }\12  .tag    { background-color: #eee; font-family: monospace;\12            padding: 2px; font-size: 80%; font-weight: normal; }\12  .timestamp { color: #555; }\12  .timestamp-kwd { color: #5f9ea0; }\12  .org-right  { margin-left: auto; margin-right: 0px;  text-align: right; }\12  .org-left   { margin-left: 0px;  margin-right: auto; text-align: left; }\12  .org-center { margin-left: auto; margin-right: auto; text-align: center; }\12  .underline { text-decoration: underline; }\12  #postamble p, #preamble p { font-size: 90%; margin: .2em; }\12  p.verse { margin-left: 3%; }\12  pre {\12    border: 1px solid #e6e6e6;\12    border-radius: 3px;\12    background-color: #f2f2f2;\12    padding: 8pt;\12    font-family: monospace;\12    overflow: auto;\12    margin: 1.2em;\12  }\12  pre.src {\12    position: relative;\12    overflow: auto;\12  }\12  pre.src:before {\12    display: none;\12    position: absolute;\12    top: -8px;\12    right: 12px;\12    padding: 3px;\12    color: #555;\12    background-color: #f2f2f299;\12  }\12  pre.src:hover:before { display: inline; margin-top: 14px;}\12  /* Languages per Org manual */\12  pre.src-asymptote:before { content: 'Asymptote'; }\12  pre.src-awk:before { content: 'Awk'; }\12  pre.src-authinfo::before { content: 'Authinfo'; }\12  pre.src-C:before { content: 'C'; }\12  /* pre.src-C++ doesn't work in CSS */\12  pre.src-clojure:before { content: 'Clojure'; }\12  pre.src-css:before { content: 'CSS'; }\12  pre.src-D:before { content: 'D'; }\12  pre.src-ditaa:before { content: 'ditaa'; }\12  pre.src-dot:before { content: 'Graphviz'; }\12  pre.src-calc:before { content: 'Emacs Calc'; }\12  pre.src-emacs-lisp:before { content: 'Emacs Lisp'; }\12  pre.src-fortran:before { content: 'Fortran'; }\12  pre.src-gnuplot:before { content: 'gnuplot'; }\12  pre.src-haskell:before { content: 'Haskell'; }\12  pre.src-hledger:before { content: 'hledger'; }\12  pre.src-java:before { content: 'Java'; }\12  pre.src-js:before { content: 'Javascript'; }\12  pre.src-latex:before { content: 'LaTeX'; }\12  pre.src-ledger:before { content: 'Ledger'; }\12  pre.src-lisp:before { content: 'Lisp'; }\12  pre.src-lilypond:before { content: 'Lilypond'; }\12  pre.src-lua:before { content: 'Lua'; }\12  pre.src-matlab:before { content: 'MATLAB'; }\12  pre.src-mscgen:before { content: 'Mscgen'; }\12  pre.src-ocaml:before { content: 'Objective Caml'; }\12  pre.src-octave:before { content: 'Octave'; }\12  pre.src-org:before { content: 'Org mode'; }\12  pre.src-oz:before { content: 'OZ'; }\12  pre.src-plantuml:before { content: 'Plantuml'; }\12  pre.src-processing:before { content: 'Processing.js'; }\12  pre.src-python:before { content: 'Python'; }\12  pre.src-R:before { content: 'R'; }\12  pre.src-ruby:before { content: 'Ruby'; }\12  pre.src-sass:before { content: 'Sass'; }\12  pre.src-scheme:before { content: 'Scheme'; }\12  pre.src-screen:before { content: 'Gnu Screen'; }\12  pre.src-sed:before { content: 'Sed'; }\12  pre.src-sh:before { content: 'shell'; }\12  pre.src-sql:before { content: 'SQL'; }\12  pre.src-sqlite:before { content: 'SQLite'; }\12  /* additional languages in org.el's org-babel-load-languages alist */\12  pre.src-forth:before { content: 'Forth'; }\12  pre.src-io:before { content: 'IO'; }\12  pre.src-J:before { content: 'J'; }\12  pre.src-makefile:before { content: 'Makefile'; }\12  pre.src-maxima:before { content: 'Maxima'; }\12  pre.src-perl:before { content: 'Perl'; }\12  pre.src-picolisp:before { content: 'Pico Lisp'; }\12  pre.src-scala:before { content: 'Scala'; }\12  pre.src-shell:before { content: 'Shell Script'; }\12  pre.src-ebnf2ps:before { content: 'ebfn2ps'; }\12  /* additional language identifiers per \"defun org-babel-execute\"\12       in ob-*.el */\12  pre.src-cpp:before  { content: 'C++'; }\12  pre.src-abc:before  { content: 'ABC'; }\12  pre.src-coq:before  { content: 'Coq'; }\12  pre.src-groovy:before  { content: 'Groovy'; }\12  /* additional language identifiers from org-babel-shell-names in\12     ob-shell.el: ob-shell is the only babel language using a lambda to put\12     the execution function name together. */\12  pre.src-bash:before  { content: 'bash'; }\12  pre.src-csh:before  { content: 'csh'; }\12  pre.src-ash:before  { content: 'ash'; }\12  pre.src-dash:before  { content: 'dash'; }\12  pre.src-ksh:before  { content: 'ksh'; }\12  pre.src-mksh:before  { content: 'mksh'; }\12  pre.src-posh:before  { content: 'posh'; }\12  /* Additional Emacs modes also supported by the LaTeX listings package */\12  pre.src-ada:before { content: 'Ada'; }\12  pre.src-asm:before { content: 'Assembler'; }\12  pre.src-caml:before { content: 'Caml'; }\12  pre.src-delphi:before { content: 'Delphi'; }\12  pre.src-html:before { content: 'HTML'; }\12  pre.src-idl:before { content: 'IDL'; }\12  pre.src-mercury:before { content: 'Mercury'; }\12  pre.src-metapost:before { content: 'MetaPost'; }\12  pre.src-modula-2:before { content: 'Modula-2'; }\12  pre.src-pascal:before { content: 'Pascal'; }\12  pre.src-ps:before { content: 'PostScript'; }\12  pre.src-prolog:before { content: 'Prolog'; }\12  pre.src-simula:before { content: 'Simula'; }\12  pre.src-tcl:before { content: 'tcl'; }\12  pre.src-tex:before { content: 'TeX'; }\12  pre.src-plain-tex:before { content: 'Plain TeX'; }\12  pre.src-verilog:before { content: 'Verilog'; }\12  pre.src-vhdl:before { content: 'VHDL'; }\12  pre.src-xml:before { content: 'XML'; }\12  pre.src-nxml:before { content: 'XML'; }\12  /* add a generic configuration mode; LaTeX export needs an additional\12     (add-to-list 'org-latex-listings-langs '(conf \" \")) in .emacs */\12  pre.src-conf:before { content: 'Configuration File'; }\12\12  table { border-collapse:collapse; }\12  caption.t-above { caption-side: top; }\12  caption.t-bottom { caption-side: bottom; }\12  td, th { vertical-align:top;  }\12  th.org-right  { text-align: center;  }\12  th.org-left   { text-align: center;   }\12  th.org-center { text-align: center; }\12  td.org-right  { text-align: right;  }\12  td.org-left   { text-align: left;   }\12  td.org-center { text-align: center; }\12  dt { font-weight: bold; }\12  .footpara { display: inline; }\12  .footdef  { margin-bottom: 1em; }\12  .figure { padding: 1em; }\12  .figure p { text-align: center; }\12  .equation-container {\12    display: table;\12    text-align: center;\12    width: 100%;\12  }\12  .equation {\12    vertical-align: middle;\12  }\12  .equation-label {\12    display: table-cell;\12    text-align: right;\12    vertical-align: middle;\12  }\12  .inlinetask {\12    padding: 10px;\12    border: 2px solid gray;\12    margin: 10px;\12    background: #ffffcc;\12  }\12  #org-div-home-and-up\12   { text-align: right; font-size: 70%; white-space: nowrap; }\12  textarea { overflow-x: auto; }\12  .linenr { font-size: smaller }\12  .code-highlighted { background-color: #ffff00; }\12  .org-info-js_info-navigation { border-style: none; }\12  #org-info-js_console-label\12    { font-size: 10px; font-weight: bold; white-space: nowrap; }\12  .org-info-js_search-highlight\12    { background-color: #ffff00; color: #000000; font-weight: bold; }\12  .org-svg { }\12</style>")
 '(org-log-done 'time)
 '(org-log-refile 'time)
 '(org-refile-allow-creating-parent-nodes 'confirm)
 '(org-refile-targets
   '((org-agenda-files :tag . "") ("todo.org" :maxlevel . 4)
     ("wiki.org" :maxlevel . 3)))
 '(org-refile-use-cache nil)
 '(org-refile-use-outline-path t)
 '(org-reverse-note-order t)
 '(org-startup-folded 'showeverything)
 '(org-todo-keywords
   '((sequence "TODO" "IN_PROGRESS" "|" "DONE" "CANCELLED")
     (sequence "DELEGATED" "|" "DONE" "CANCELLED")))
 '(org-use-property-inheritance '("EXPORT_OPTIONS"))
 '(package-selected-packages
   '(ag agent-shell bats-mode bazel better-defaults browse-kill-ring cider
        clojure-mode-extra-font-locking coffee-mode csv-mode
        dockerfile-mode eat edit-indirect expand-region fixme-mode forge
        go-mode htmlize ido-ubiquitous ido-vertical-mode inheritenv
        jq-mode langtool magit markdown-mode org-contrib orgit
        outline-indent ox-slack paredit polymode projectile
        protobuf-mode sed-mode smex swift-mode terraform-mode
        typescript-mode vterm websocket xclip yaml-mode))
 '(package-vc-selected-packages
   '((claude-code :url "https://github.com/stevemolitor/claude-code.el")
     (monet :url "https://github.com/stevemolitor/monet")))
 '(projectile-mode t nil (projectile))
 '(python-check-command "pylint -f parseable")
 '(safe-local-variable-values
   '((sh-indent-for-case-alt . ++) (sh-indent-for-case-label . +)))
 '(search-default-mode 'char-fold-to-regexp)
 '(sentence-end-double-space nil)
 '(sh-basic-offset 2)
 '(tab-width 2)
 '(warning-suppress-types '((org-babel) (org-babel)))
 '(whitespace-line-column nil)
 '(whitespace-style
   '(face trailing tabs newline empty space-after-tab space-before-tab
          tab-mark))
 '(winner-mode t))
(custom-set-faces
 ;; custom-set-faces was added by Custom.
 ;; If you edit it by hand, you could mess it up, so be careful.
 ;; Your init file should contain only one such instance.
 ;; If there is more than one, they won't work right.
 '(match ((t (:inherit secondary-selection)))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; forge / ghub authentication via the gh CLI
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(require 'auth-source)
(require 'cl-lib)
(require 'subr-x)

(defun ide-forge--gh-token (account)
  (let ((token (string-trim
                (shell-command-to-string
                 (format "gh auth token --hostname github.com --user %s"
                         (shell-quote-argument account))))))
    (and (not (string-empty-p token)) token)))

(cl-defun ide-forge--gh-auth-search (&rest _ &key host user &allow-other-keys)
  (when (and (stringp host)
             (member host '("api.github.com" "github.com"))
             (stringp user)
             (string-match "\\`\\(.+\\)\\^[^^]+\\'" user))
    (let ((account (match-string 1 user)))
      (list (list :host host
                  :user user
                  :secret (apply-partially #'ide-forge--gh-token account))))))

(defun ide-forge--gh-auth-parser (entry)
  (when (eq entry 'gh-forge)
    (auth-source-backend :source "gh-forge"
                         :type 'gh-forge
                         :search-function #'ide-forge--gh-auth-search)))

(add-hook 'auth-source-backend-parser-functions #'ide-forge--gh-auth-parser)
(add-to-list 'auth-sources 'gh-forge)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Control server
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(require 'server)

;;; Named per pid rather than the default "server" so bare emacsclient
;;; never lands in an arbitrary Emacs; callers must ask for a specific
;;; one with emacsclient -s timvisher-<pid>.
(defun ide-control-server-start ()
  "Start this Emacs's timvisher-<pid> control server unless one is live.

An Emacs that already runs a server (a daemon, or one started by
hand) keeps it under its existing name."
  (unless (process-live-p server-process)
    (setq server-name (format "timvisher-%d" (emacs-pid)))
    ;; Demoted so a socket path over the OS limit (a long $TMPDIR)
    ;; costs only the control server, not the rest of init.
    (with-demoted-errors "Control server not started: %S"
      (server-start))))

(ide-control-server-start)

(load (expand-file-name "timvisher-agent-shell-send" user-emacs-directory) nil t)
(load (expand-file-name "timvisher-agent-shell-recover" user-emacs-directory) nil t)
(load (expand-file-name "timvisher-agent-shell-start" user-emacs-directory) nil t)
(load (expand-file-name "timvisher-agent-shell-startup" user-emacs-directory) nil t)
(load (expand-file-name "timvisher-agent-shell-permission" user-emacs-directory) nil t)

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Load AI tooling
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(defvar timvisher-op-environment-references
  '(("OPENAI_API_KEY" . "op://Private/OpenAI API Secret Key/credential")
    ("ANTHROPIC_API_KEY" . "op://Private/Anthropic API Key/credential"))
  "Environment variables agent-shell's agents read, and their 1Password references.

A variable rather than a constant so system extensions can append
their own references, which they must do at load time: that is before
agent-shell's :config resolves the whole list in one `op run'.")

(defun timvisher-load-op-environment-variables ()
  "Resolve the agents' API keys through 1Password into Emacs's environment.

Only variables in `timvisher-op-environment-references' that don't
already hold a real value (unset, or still an op:// reference) are
resolved, with one `op run'.  Without op on PATH (a workspace) nothing
is run and nothing is set: the agents use their own login.  When op
fails, a warning is shown and the unresolved variables are unset, so no
op:// placeholder is left behind.  Returns the number of variables
resolved."
  (interactive)
  (let ((wanted (seq-remove (lambda (ref)
                              (let ((value (getenv (car ref))))
                                (and value (not (string-prefix-p "op://" value)))))
                            timvisher-op-environment-references))
        (resolved 0))
    (cond
     ((null wanted) 0)
     ((not (executable-find "op"))
      (dolist (ref wanted)
        (when (string-prefix-p "op://" (or (getenv (car ref)) ""))
          (setenv (car ref) nil)))
      (message "No op on PATH; agents will use their own login for %s."
               (mapconcat #'car wanted ", "))
      0)
     (t
      (with-temp-buffer
        ;; Not setenv: the op:// references stay out of Emacs's environment;
        ;; only op run sees them.
        (if (/= 0 (let ((process-environment
                         (append (mapcar (lambda (ref) (format "%s=%s" (car ref) (cdr ref)))
                                         wanted)
                                 process-environment)))
                    (call-process-shell-command "op run --no-masking -- env" nil t)))
            (display-warning 'timvisher-op "op run failed; agents will use their own login.")
          (goto-char (point-min))
          (while (re-search-forward "^\\([^=\n]+\\)=\\(.*\\)$" nil t)
            (let ((key (match-string 1))
                  (value (match-string 2)))
              (when (and (assoc key wanted) (not (string-prefix-p "op://" value)))
                (setenv key value)
                (setq resolved (1+ resolved)))))))
      (dolist (ref wanted)
        (when (string-prefix-p "op://" (or (getenv (car ref)) ""))
          (setenv (car ref) nil)))
      (when (< resolved (length wanted))
        (display-warning 'timvisher-op
                         (format "Resolved %d of %d 1Password references."
                                 resolved (length wanted))))
      resolved))))

(defun timvisher-agent-shell-authentication (maker variable)
  "Authentication from MAKER for the key in VARIABLE, else login."
  (let ((key (getenv variable)))
    (if (and key (not (string-empty-p key)))
        (funcall maker :api-key key)
      (funcall maker :login t))))

(dolist (p '("acp_el" "shell_maker" "agent_shell"))
  (if-let (p (getenv (format "timvisher_%s_checkout" p)))
      (progn
        (add-to-list 'load-path (directory-file-name p))
        (dolist (elc (directory-files p t "\\.elc\\'"))
          (delete-file elc)))))

(defun timvisher-agent-shell-mcp-servers ()
  "Return the MCP servers agent-shell offers to every agent.

Homebrew's `brew mcp-server' is found with `executable-find', so it
resolves to /opt/homebrew on macOS and /home/linuxbrew/.linuxbrew on
Linux, and is left out where there is no brew.  The screencap server is
included only when its executable exists."
  `(,@(let ((brew (executable-find "brew")))
        (when brew
          `(((name . "homebrew")
             (command . ,brew)
             (args . ("mcp-server"))
             (env . ())))))
    ,@(let ((screencap (expand-file-name "~/.local/bin/macos-screencap-mcp")))
        (when (file-executable-p screencap)
          `(((name . "screencap")
             (command . ,screencap)
             (args . ())
             (env . (((name . "SCREENCAP_OUTPUT_DIR")
                      (value . ,(expand-file-name "~/Downloads")))))))))))

(use-package agent-shell
  :ensure t
  :defer t
  :commands (agent-shell-anthropic-start-claude-code
             agent-shell-openai-start-codex
             agent-shell-resume-session)
  :bind (("C-c A" . agent-shell)
         ("C-c R" . agent-shell-resume-session)
         :map agent-shell-mode-map
         ("C-c F" . agent-shell-fork)
         ("C-c C" . agent-shell-prompt-compose))
  :custom
  (agent-shell-session-strategy 'new)
  (agent-shell-cwd-function (lambda () command-line-default-directory))
  (agent-shell-preferred-agent-config 'claude-code)
  (agent-shell-file-completion-enabled nil)
  (agent-shell-command-completion-enabled nil)
  :init
  (setq agent-shell-mcp-servers (timvisher-agent-shell-mcp-servers))
  :config
  (setq acp-logging-enabled t)
  (setq agent-shell-logging-enabled t)
  ;; Not the 100MB default: across a dozen shells that held over 500MB and
  ;; left Emacs too slow to answer timvisher_emacs's 3s probes.
  (setq acp--log-buffer-max-bytes (* 2 1000 1000))
  (setq agent-shell--log-buffer-max-bytes (* 2 1000 1000))

  ;; Load 1Password secrets for agent authentication
  (timvisher-load-op-environment-variables)

  (setq agent-shell-anthropic-authentication
        (timvisher-agent-shell-authentication
         #'agent-shell-anthropic-make-authentication "ANTHROPIC_API_KEY"))

  (setq agent-shell-openai-authentication
        (timvisher-agent-shell-authentication
         #'agent-shell-openai-make-authentication "OPENAI_API_KEY"))

  (add-to-list 'display-buffer-alist
               '("\\[viewport\\]\\'"
                 (display-buffer-reuse-window display-buffer-below-selected)
                 (window-height . 0.3)))

  (load (expand-file-name "timvisher-agent-shell-alert" user-emacs-directory) nil t)
  (add-hook 'agent-shell-mode-hook #'timvisher-agent-shell-alert-subscribe))

;; (use-package agent-shell-mcp-oauth
;;   :load-path "~/git/timvisher-dd/agent-shell-mcp-oauth/main"
;;   :after agent-shell)

(defun timvisher-EXP-claude-source-link ()
  "Copy a Claude-formatted source link for the current file/region.
Format: @/path/to/file:line or @/path/to/file:start-end

In dired buffers:
  - With active region: @ files in region (including partially enclosed)
  - With marked files: @ all marked files
  - Otherwise: @ file at point (resolving . and ..)

In regular file buffers:
  - On line 1 without region: @ whole file
  - With region on line 1: @ line 1 only
  - Otherwise: @ current line or region"
  (interactive)
  (cond
   ;; Handle dired buffers
   ((eq major-mode 'dired-mode)
    (let* ((files
            (cond
             ;; Active region: collect files in region
             ((use-region-p)
              (save-excursion
                (let ((start (region-beginning))
                      (end (region-end))
                      files)
                  (goto-char start)
                  (while (<= (point) end)
                    (when-let ((file (dired-get-filename nil t)))
                      (unless (member (file-name-nondirectory file) '("." ".."))
                        (push file files)))
                    (forward-line 1))
                  (nreverse files))))

             ;; Marked files exist
             ((save-excursion
                (goto-char (point-min))
                (re-search-forward dired-re-mark nil t))
              (dired-get-marked-files))

             ;; File at point
             (t
              (when-let ((file (dired-get-filename nil t)))
                (let ((basename (file-name-nondirectory file)))
                  (list (cond
                         ((string= basename ".") default-directory)
                         ((string= basename "..") (file-name-directory (directory-file-name default-directory)))
                         (t file))))))))
           (link (mapconcat (lambda (f) (format "@%s" f)) files "\n")))
      (if files
          (progn
            (kill-new link)
            (message "Copied to kill ring: %s" link))
        (error "No file at point"))))

   ;; Handle regular file buffers
   (t
    (let* ((file-path (buffer-file-name))
           (line-range (source-link--get-line-range))
           (start-line (plist-get line-range :start-line))
           (end-line (plist-get line-range :end-line))
           (link (cond
                  ;; Line 1 without region: @ whole file
                  ((and (= start-line 1) (= end-line 1) (not (use-region-p)))
                   (format "@%s" file-path))
                  ;; Range or single line with explicit selection
                  ((/= start-line end-line)
                   (format "@%s:%d-%d" file-path start-line end-line))
                  ;; Single line
                  (t
                   (format "@%s:%d" file-path start-line)))))
      (if file-path
          (progn
            (kill-new link)
            (message "Copied to kill ring: %s" link))
        (error "Buffer is not visiting a file"))))))

;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;
;;; Load system extensions
;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;;

(when (file-accessible-directory-p (ide--system-extension-theme-directory-name))
  (seq-doseq (directory-file (directory-files (ide--system-extension-theme-directory-name)
                                              nil
                                              "[^.]+"))
    (add-to-list 'custom-theme-load-path
                 (concat (ide--system-extension-theme-directory-name)
                         "/"
                         directory-file))
    (add-to-list 'load-path
                 (concat (ide--system-extension-theme-directory-name)
                         "/"
                         directory-file))))

(when (file-exists-p (ide--xdg-extension-directory-name))
  (add-to-list 'load-path (ide--xdg-extension-directory-name))
  (seq-map #'load-file
           (directory-files (ide--xdg-extension-directory-name) t "^[^.]")))

(put 'magit-clean 'disabled nil)

(require 'vc-git)

(when ide-magit-auto-status
  (when (vc-git-responsible-p default-directory)
   (magit-status)
   (delete-other-windows)))

(put 'scroll-left 'disabled nil)

(message "Started up in %.2f seconds" (float-time (time-subtract (current-time) startup-time)))
