;;; timvisher-agent-shell-startup-test.el --- Tests for timvisher-agent-shell-startup -*- lexical-binding: t; -*-

;;; Commentary:
;; Starting an agent-shell at startup from the environment, with
;; agent-shell's entry points stubbed so no agent runs.  Each test
;; let-binds the startup variables and XDG_STATE_HOME, so neither this
;; Emacs's own startup state nor the real ntmux3 state directory is
;; touched.  One test starts a separate batch Emacs to see the
;; environment consumed the way a real startup consumes it.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'timvisher-agent-shell-startup)

(defmacro test-timvisher-agent-shell-startup--with-stubs (&rest body)
  "Run BODY with agent-shell stubbed and the startup variables isolated.

BODY sees `started' (each start's arguments), `inserted' (each insert's
arguments), `warnings' (each warning's message), `shell' (the buffer
the stubbed start returns), `session-id' (what that shell reports; nil
until set) and `state-home' (a temporary XDG_STATE_HOME)."
  (declare (indent 0))
  `(let* ((shell (generate-new-buffer "shell-at-startup"))
          (state-home (make-temp-file "tvass-state" t))
          (process-environment (cons (concat "XDG_STATE_HOME=" state-home) process-environment))
          (timvisher-agent-shell-startup-agent nil)
          (timvisher-agent-shell-startup-prompt-file nil)
          (timvisher-agent-shell-startup-ntmux3-execution nil)
          (timvisher-agent-shell-startup-poll-interval 0.05)
          (started nil) (inserted nil) (warnings nil) (session-id nil))
     (unwind-protect
         (cl-letf (((symbol-function 'agent-shell-anthropic-make-claude-code-config)
                    (lambda () 'claude-config))
                   ((symbol-function 'agent-shell-openai-make-codex-config)
                    (lambda () 'codex-config))
                   ((symbol-function 'agent-shell--start)
                    (lambda (&rest args) (push args started) shell))
                   ((symbol-function 'agent-shell--insert-to-shell-buffer)
                    (lambda (&rest args) (push args inserted)))
                   ((symbol-function 'agent-shell--state)
                    (lambda () `((:session . ((:id . ,session-id))))))
                   ((symbol-function 'display-warning)
                    (lambda (_type message &rest _) (push message warnings))))
           ,@body)
       (when (buffer-live-p shell) (kill-buffer shell))
       (delete-directory state-home t))))

(defun test-timvisher-agent-shell-startup--record (state-home execution)
  "Return the agent-shell record of ntmux3 run EXECUTION under STATE-HOME, or nil."
  (let ((file (expand-file-name (format "timvisher/ntmux3/executions/%s/agent-shell.json" execution)
                                state-home)))
    (when (file-exists-p file)
      (with-temp-buffer
        (insert-file-contents file)
        (json-parse-buffer :object-type 'alist)))))

(defun test-timvisher-agent-shell-startup--await-record (state-home execution)
  "Wait up to 5s for the agent-shell record of EXECUTION under STATE-HOME."
  (let ((deadline (+ (float-time) 5))
        (record nil))
    (while (and (not (setq record (test-timvisher-agent-shell-startup--record state-home execution)))
                (< (float-time) deadline))
      (accept-process-output nil 0.05))
    record))

(ert-deftest test-timvisher-agent-shell-startup-consumes-the-environment ()
  "A starting Emacs takes the variables and leaves them out of its children's environment."
  (let* ((library (locate-library "timvisher-agent-shell-startup"))
         (process-environment
          (append '("TIMVISHER_AGENT_SHELL_AGENT=codex"
                    "TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE=/tmp/x.prompt"
                    "TIMVISHER_NTMUX3_EXECUTION=2026-12-02T-09-07-04-0500")
                  process-environment))
         (output
          (with-temp-buffer
            (call-process (expand-file-name invocation-name invocation-directory) nil (list t nil) nil
                          "--batch" "-Q" "-L" (file-name-directory library)
                          "-l" "timvisher-agent-shell-startup"
                          "--eval"
                          (prin1-to-string
                           '(princ (json-serialize
                                    (vector timvisher-agent-shell-startup-agent
                                            timvisher-agent-shell-startup-prompt-file
                                            timvisher-agent-shell-startup-ntmux3-execution
                                            (or (getenv "TIMVISHER_AGENT_SHELL_AGENT") :null)
                                            (with-temp-buffer
                                              (call-process "env" nil t)
                                              (if (re-search-backward
                                                   "^\\(TIMVISHER_AGENT_SHELL\\|TIMVISHER_NTMUX3\\)" nil t)
                                                  "leaked"
                                                "clean")))))))
            (goto-char (point-max))
            (forward-line 0)
            (buffer-substring (point) (point-max)))))
    (should (equal ["codex" "/tmp/x.prompt" "2026-12-02T-09-07-04-0500" :null "clean"]
                   (json-parse-string output)))))

(ert-deftest test-timvisher-agent-shell-startup-empty-variables-are-unset ()
  "An empty variable counts as unset, and is removed all the same."
  (let ((process-environment (cons "TIMVISHER_AGENT_SHELL_AGENT=" process-environment))
        (timvisher-agent-shell-startup-agent 'stale)
        (timvisher-agent-shell-startup-prompt-file 'stale)
        (timvisher-agent-shell-startup-ntmux3-execution 'stale))
    (timvisher-agent-shell-startup-consume-environment)
    (should-not timvisher-agent-shell-startup-agent)
    (should-not (getenv "TIMVISHER_AGENT_SHELL_AGENT"))))

(ert-deftest test-timvisher-agent-shell-startup-starts-and-reports-the-session ()
  "A prompt file starts one claude shell with its contents and reports the session."
  (let ((prompt (make-temp-file "tvass" nil nil "From the test agent\n\nGo `now`, \"$HOME\".\n")))
    (unwind-protect
        (test-timvisher-agent-shell-startup--with-stubs
          (setq timvisher-agent-shell-startup-prompt-file prompt
                timvisher-agent-shell-startup-ntmux3-execution "exec-1")
          (timvisher-agent-shell-startup-run)
          (should (equal 1 (length started)))
          (should (eq 'claude-config (plist-get (car started) :config)))
          (should (equal `((:shell-buffer ,shell :text "From the test agent\n\nGo `now`, \"$HOME\"." :submit t :no-focus t))
                         inserted))
          (should-not (test-timvisher-agent-shell-startup--record state-home "exec-1"))
          (setq session-id "sess-1")
          (let ((record (test-timvisher-agent-shell-startup--await-record state-home "exec-1")))
            (should (equal "started" (alist-get 'state record)))
            (should (equal "claude" (alist-get 'agent record)))
            (should (equal "sess-1" (alist-get 'session_id record)))
            (should (equal (buffer-name shell) (alist-get 'buffer record)))
            (should (equal (emacs-pid) (alist-get 'emacs_pid record))))
          (should-not warnings)
          (timvisher-agent-shell-startup-run)
          (should (equal 1 (length started))))
      (delete-file prompt))))

(ert-deftest test-timvisher-agent-shell-startup-agent-without-a-prompt ()
  "An agent alone starts that agent's shell with nothing submitted."
  (test-timvisher-agent-shell-startup--with-stubs
    (setq timvisher-agent-shell-startup-agent "codex")
    (timvisher-agent-shell-startup-run)
    (should (eq 'codex-config (plist-get (car started) :config)))
    (should-not inserted)))

(ert-deftest test-timvisher-agent-shell-startup-nothing-asked ()
  "With no variables set, nothing starts and nothing is reported."
  (test-timvisher-agent-shell-startup--with-stubs
    (setq timvisher-agent-shell-startup-ntmux3-execution "exec-2")
    (timvisher-agent-shell-startup-run)
    (should-not started)
    (should-not warnings)
    (should-not (test-timvisher-agent-shell-startup--record state-home "exec-2"))))

(ert-deftest test-timvisher-agent-shell-startup-unreadable-prompt-file ()
  "A missing prompt file is a warning and a failed record, and starts nothing."
  (test-timvisher-agent-shell-startup--with-stubs
    (setq timvisher-agent-shell-startup-prompt-file "/no/such/prompt.md"
          timvisher-agent-shell-startup-ntmux3-execution "exec-3")
    (timvisher-agent-shell-startup-run)
    (should-not started)
    (should (string-match-p "/no/such/prompt\\.md is not a readable file" (car warnings)))
    (let ((record (test-timvisher-agent-shell-startup--record state-home "exec-3")))
      (should (equal "failed" (alist-get 'state record)))
      (should (equal (car warnings) (alist-get 'message record))))))

(ert-deftest test-timvisher-agent-shell-startup-unknown-agent ()
  "An agent start that signals is a warning and a failed record."
  (test-timvisher-agent-shell-startup--with-stubs
    (setq timvisher-agent-shell-startup-agent "gemini"
          timvisher-agent-shell-startup-ntmux3-execution "exec-4")
    (timvisher-agent-shell-startup-run)
    (should-not started)
    (should (equal "failed" (alist-get 'state (test-timvisher-agent-shell-startup--record state-home "exec-4"))))
    (should (string-match-p "gemini" (car warnings)))))

(ert-deftest test-timvisher-agent-shell-startup-shell-goes-away ()
  "A shell killed before it has a session is reported as failed."
  (test-timvisher-agent-shell-startup--with-stubs
    (setq timvisher-agent-shell-startup-agent "claude"
          timvisher-agent-shell-startup-ntmux3-execution "exec-5")
    (timvisher-agent-shell-startup-run)
    (kill-buffer shell)
    (let ((record (test-timvisher-agent-shell-startup--await-record state-home "exec-5")))
      (should (equal "failed" (alist-get 'state record)))
      (should (string-match-p "went away" (alist-get 'message record))))))

(ert-deftest test-timvisher-agent-shell-startup-session-deadline ()
  "A shell with no session by the deadline is reported as failed."
  (test-timvisher-agent-shell-startup--with-stubs
    (let ((timvisher-agent-shell-startup-session-timeout 0))
      (setq timvisher-agent-shell-startup-agent "claude"
            timvisher-agent-shell-startup-ntmux3-execution "exec-6")
      (timvisher-agent-shell-startup-run)
      (let ((record (test-timvisher-agent-shell-startup--await-record state-home "exec-6")))
        (should (equal "failed" (alist-get 'state record)))
        (should (string-match-p "had no session after 0s" (alist-get 'message record)))))))

(provide 'timvisher-agent-shell-startup-test)
;;; timvisher-agent-shell-startup-test.el ends here
