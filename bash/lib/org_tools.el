;;; org_tools.el --- Startup for the bash/bin org-* tools -*- lexical-binding: t -*-

;; Loading all of ~/.config/emacs/init.el per call took seconds; the tools
;; only need its Customize settings (org-todo-keywords,
;; org-adapt-indentation, ...), so only its custom-set-variables form is
;; evaluated, keeping init.el the one place those settings live.

(with-temp-buffer
  (insert-file-contents (expand-file-name "~/.config/emacs/init.el"))
  (let ((done nil))
    (while (not done)
      (let ((form (condition-case nil
                      (read (current-buffer))
                    (end-of-file (setq done t) nil))))
        (when (eq (car-safe form) 'custom-set-variables)
          (eval form t))))))

(require 'org)

;;; org_tools.el ends here
