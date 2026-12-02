;;; timvisher-agent-shell-startup.el --- Start an agent-shell when Emacs starts -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; An Emacs started with TIMVISHER_AGENT_SHELL_AGENT (claude or codex)
;; or TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE in its environment
;; starts that agent-shell once startup is done and submits the file's
;; contents to it.  Setting only the file means claude.
;;
;; TIMVISHER_NTMUX3_EXECUTION names the ntmux3 run that started this
;; Emacs.  When it is set, the agent-shell's outcome is written as JSON
;; to agent-shell.json in that run's directory,
;; $XDG_STATE_HOME/timvisher/ntmux3/executions/<id>/, for ntmux3 to read.
;;
;; All three are read when this file loads and removed from Emacs's
;; environment, so nothing Emacs runs inherits them.

;;; Code:

(require 'subr-x)
(require 'timvisher-agent-shell-start)

(defvar timvisher-agent-shell-startup-agent nil
  "The agent to start at startup, from TIMVISHER_AGENT_SHELL_AGENT.")

(defvar timvisher-agent-shell-startup-prompt-file nil
  "The prompt file to submit at startup.

From TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE.")

(defvar timvisher-agent-shell-startup-ntmux3-execution nil
  "The ntmux3 run that started this Emacs, from TIMVISHER_NTMUX3_EXECUTION.")

(defvar timvisher-agent-shell-startup-session-timeout 180
  "Seconds to wait for the started agent-shell's session before calling it failed.")

(defvar timvisher-agent-shell-startup-poll-interval 1
  "Seconds between checks for the started agent-shell's session.")

(defun timvisher-agent-shell-startup--take (variable)
  "Unset environment VARIABLE and return its value, or nil when unset or empty."
  (let ((value (getenv variable)))
    (setenv variable nil)
    (unless (or (null value) (string-empty-p value))
      value)))

(defun timvisher-agent-shell-startup-consume-environment ()
  "Move the startup variables out of the environment into their Lisp variables."
  (setq timvisher-agent-shell-startup-agent
        (timvisher-agent-shell-startup--take "TIMVISHER_AGENT_SHELL_AGENT")
        timvisher-agent-shell-startup-prompt-file
        (timvisher-agent-shell-startup--take "TIMVISHER_AGENT_SHELL_INITIAL_PROMPT_FILE")
        timvisher-agent-shell-startup-ntmux3-execution
        (timvisher-agent-shell-startup--take "TIMVISHER_NTMUX3_EXECUTION")))

(defun timvisher-agent-shell-startup--ntmux3-directory (execution)
  "Return the directory of ntmux3 run EXECUTION."
  (let ((state (getenv "XDG_STATE_HOME")))
    (expand-file-name (concat "timvisher/ntmux3/executions/" execution)
                      (if (or (null state) (string-empty-p state))
                          "~/.local/state"
                        state))))

(defun timvisher-agent-shell-startup--report (record)
  "Write RECORD, an alist, as the agent-shell outcome of this Emacs's ntmux3 run.

Does nothing when no ntmux3 run started this Emacs.  The file is
replaced in one rename, so a reader never sees half of it."
  (when-let* ((execution timvisher-agent-shell-startup-ntmux3-execution))
    (condition-case err
        (let* ((directory (timvisher-agent-shell-startup--ntmux3-directory execution))
               (file (expand-file-name "agent-shell.json" directory))
               (temp (progn
                       (make-directory directory t)
                       (make-temp-file (concat file ".")))))
          (with-temp-file temp
            (insert (json-serialize `((emacs_pid . ,(emacs-pid)) ,@record)) "\n"))
          (rename-file temp file t))
      (error
       (display-warning 'timvisher-agent-shell-startup
                        (format "Could not report the agent-shell to ntmux3 run %s: %s"
                                execution (error-message-string err))
                        :error)))))

(defun timvisher-agent-shell-startup--fail (agent message)
  "Report that no AGENT agent-shell started, saying MESSAGE."
  (display-warning 'timvisher-agent-shell-startup message :error)
  (timvisher-agent-shell-startup--report
   `((state . "failed") (agent . ,agent) (message . ,message))))

(defun timvisher-agent-shell-startup--poll (buffer-name agent deadline)
  "Check the AGENT agent-shell BUFFER-NAME for its session; non-nil once decided.

Reports the session once it has one, or a failure when the buffer is
gone or DEADLINE (a `float-time') has passed without one."
  (let* ((status (json-parse-string (timvisher-agent-shell-start-status buffer-name)
                                    :object-type 'alist :null-object nil :false-object nil))
         (session-id (alist-get 'session_id status)))
    (cond
     (session-id
      (timvisher-agent-shell-startup--report
       `((state . "started") (agent . ,agent) (buffer . ,buffer-name) (session_id . ,session-id)))
      t)
     ((not (alist-get 'live status))
      (timvisher-agent-shell-startup--fail
       agent (format "The %s agent-shell %s went away before opening a session." agent buffer-name))
      t)
     ((< deadline (float-time))
      (timvisher-agent-shell-startup--fail
       agent (format "The %s agent-shell %s had no session after %ss; it may still open one."
                     agent buffer-name timvisher-agent-shell-startup-session-timeout))
      t))))

(defun timvisher-agent-shell-startup--watch (buffer-name agent)
  "Poll the AGENT agent-shell BUFFER-NAME until its session is decided."
  (let ((deadline (+ (float-time) timvisher-agent-shell-startup-session-timeout))
        (timer nil))
    (setq timer
          (run-at-time
           timvisher-agent-shell-startup-poll-interval
           timvisher-agent-shell-startup-poll-interval
           (lambda ()
             (when (condition-case err
                       (timvisher-agent-shell-startup--poll buffer-name agent deadline)
                     (error
                      (timvisher-agent-shell-startup--fail
                       agent (format "Watching the %s agent-shell %s failed: %s"
                                     agent buffer-name (error-message-string err)))
                      t))
               (cancel-timer timer)))))))

(defun timvisher-agent-shell-startup-run ()
  "Start the agent-shell the startup variables asked for, if any, once."
  (let ((agent (or timvisher-agent-shell-startup-agent
                   (and timvisher-agent-shell-startup-prompt-file "claude")))
        (prompt-file timvisher-agent-shell-startup-prompt-file))
    (setq timvisher-agent-shell-startup-agent nil
          timvisher-agent-shell-startup-prompt-file nil)
    (when agent
      (if (and prompt-file
               (not (and (file-regular-p prompt-file) (file-readable-p prompt-file))))
          (timvisher-agent-shell-startup--fail
           agent (format "The initial prompt file %s is not a readable file, so no %s agent-shell was started."
                         prompt-file agent))
        (condition-case err
            (timvisher-agent-shell-startup--watch
             (alist-get 'buffer (json-parse-string (timvisher-agent-shell-start agent prompt-file)
                                                   :object-type 'alist))
             agent)
          (error
           (timvisher-agent-shell-startup--fail
            agent (format "Starting the %s agent-shell failed: %s"
                          agent (error-message-string err)))))))))

(timvisher-agent-shell-startup-consume-environment)
(add-hook 'emacs-startup-hook #'timvisher-agent-shell-startup-run)

(provide 'timvisher-agent-shell-startup)
;;; timvisher-agent-shell-startup.el ends here
