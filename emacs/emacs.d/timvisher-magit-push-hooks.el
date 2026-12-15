;;; timvisher-magit-push-hooks.el --- Run timvisher_gh's push post-hooks after magit pushes -*- lexical-binding: t; -*-

;;; Commentary:
;;
;; Once a magit push of the current branch succeeds, run `timvisher_gh
;; pr hooks push post' in its worktree, as `timvisher_gh pr push' runs
;; the push post-hooks after pushing, so a push from magit requests an
;; ARP review on DataDog and ddoghq PRs too.

;;; Code:

(declare-function magit-get-current-branch "magit-git")

(defvar timvisher-magit-push-hooks-command '("timvisher_gh" "pr" "hooks" "push" "post")
  "Command run in the worktree after a magit push of its current branch succeeds.")

(defvar timvisher-magit-push-hooks-buffer-name "*timvisher_gh push hooks*"
  "Name of the buffer that collects the push hooks' output.")

(defun timvisher-magit-push-hooks--run (directory)
  "Run `timvisher-magit-push-hooks-command' in DIRECTORY without waiting.

Report in the echo area when it ends; its output goes to the buffer
named by `timvisher-magit-push-hooks-buffer-name'."
  (let ((default-directory directory)
        (buffer (get-buffer-create timvisher-magit-push-hooks-buffer-name)))
    (with-current-buffer buffer
      (goto-char (point-max))
      (insert (format "\n$ %s  # in %s\n" (string-join timvisher-magit-push-hooks-command " ") directory)))
    (make-process
     :name "timvisher-magit-push-hooks"
     :buffer buffer
     :command timvisher-magit-push-hooks-command
     :noquery t
     :sentinel (lambda (process _event)
                 (unless (process-live-p process)
                   (message (if (zerop (process-exit-status process))
                                "timvisher_gh push hooks done in %s"
                              "timvisher_gh push hooks failed in %s; see %s")
                            directory timvisher-magit-push-hooks-buffer-name))))))

(defun timvisher-magit-push-hooks--around-git-push (push branch target args)
  "Call PUSH with BRANCH, TARGET and ARGS, and return its process.

When BRANCH is the current branch, run the push hooks once the push
succeeds.  Pushing any other branch runs nothing: the hooks report the
worktree's HEAD as what was pushed."
  (let ((directory default-directory)
        (current (equal branch (magit-get-current-branch)))
        (process (funcall push branch target args)))
    (when (and current (processp process))
      (add-function :after (process-sentinel process)
                    (lambda (process _event)
                      (when (and (eq (process-status process) 'exit)
                                 (zerop (process-exit-status process)))
                        (timvisher-magit-push-hooks--run directory)))))
    process))

;; Advising magit-git-push, not magit-run-git-async: every push of a
;; branch goes through it, while tag, refspec and matching pushes,
;; which have no PR to hook, bypass it.
(advice-add 'magit-git-push :around #'timvisher-magit-push-hooks--around-git-push)

(provide 'timvisher-magit-push-hooks)
;;; timvisher-magit-push-hooks.el ends here
