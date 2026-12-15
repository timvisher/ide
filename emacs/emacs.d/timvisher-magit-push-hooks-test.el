;;; timvisher-magit-push-hooks-test.el --- Tests for timvisher-magit-push-hooks -*- lexical-binding: t; -*-

;;; Commentary:
;; The push advice with a real git stand-in process (true or false)
;; and the hook runner stubbed, then the runner itself with its command
;; swapped for one that prints where it ran.

;;; Code:

(require 'ert)
(require 'cl-lib)
(require 'timvisher-magit-push-hooks)

(defun test-timvisher-magit-push-hooks--wait (process done)
  "Process input until PROCESS has ended and DONE returns non-nil."
  (let ((deadline (+ (float-time) 10)))
    (while (and (or (process-live-p process) (not (funcall done)))
                (< (float-time) deadline))
      (accept-process-output nil 0.05))))

(defun test-timvisher-magit-push-hooks--push (program branch current)
  "Push BRANCH through the advice with PROGRAM standing in for git.

CURRENT is the branch magit reports as current.  Return the directories
the hooks would have run in."
  (let ((ran nil)
        (finished nil)
        (default-directory temporary-file-directory))
    (cl-letf (((symbol-function 'magit-get-current-branch) (lambda () current))
              ((symbol-function 'timvisher-magit-push-hooks--run)
               (lambda (directory) (push directory ran))))
      (let ((process (timvisher-magit-push-hooks--around-git-push
                      (lambda (&rest _)
                        (make-process :name "test-push" :command (list program) :noquery t
                                      :sentinel #'ignore))
                      branch "origin/feature" nil)))
        (add-function :after (process-sentinel process)
                      (lambda (&rest _) (setq finished t)))
        (test-timvisher-magit-push-hooks--wait process (lambda () finished))
        ran))))

(ert-deftest test-timvisher-magit-push-hooks-run-after-pushing-the-current-branch ()
  "A successful push of the current branch runs the hooks where it ran."
  (should (equal (list temporary-file-directory)
                 (test-timvisher-magit-push-hooks--push "true" "feature" "feature"))))

(ert-deftest test-timvisher-magit-push-hooks-skip-a-failed-push ()
  "A failed push runs no hooks."
  (should-not (test-timvisher-magit-push-hooks--push "false" "feature" "feature")))

(ert-deftest test-timvisher-magit-push-hooks-skip-another-branch ()
  "Pushing a branch other than the current one runs no hooks."
  (should-not (test-timvisher-magit-push-hooks--push "true" "other" "feature")))

(ert-deftest test-timvisher-magit-push-hooks-run-logs-to-the-buffer ()
  "The runner runs its command in the directory and logs to its buffer."
  (let* ((directory (file-name-as-directory (make-temp-file "magit-push-hooks" t)))
         (timvisher-magit-push-hooks-buffer-name " *test-timvisher-magit-push-hooks*")
         (timvisher-magit-push-hooks-command '("pwd")))
    (unwind-protect
        (let ((process (timvisher-magit-push-hooks--run directory)))
          (test-timvisher-magit-push-hooks--wait process (lambda () t))
          (with-current-buffer timvisher-magit-push-hooks-buffer-name
            (should (string-match-p (regexp-quote (format "$ pwd  # in %s" directory)) (buffer-string)))
            (should (string-match-p (regexp-quote (directory-file-name (file-truename directory)))
                                    (buffer-string)))))
      (kill-buffer timvisher-magit-push-hooks-buffer-name)
      (delete-directory directory t))))

(provide 'timvisher-magit-push-hooks-test)
;;; timvisher-magit-push-hooks-test.el ends here
