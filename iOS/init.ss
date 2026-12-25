#!tuna
(import (tuna) (tables))

;;; Core
(use-plugin jobs)
(use-plugin document)
(use-plugin commands)
(use-plugin buffers)
(use-plugin web)
(use-plugin keys)
(use-plugin ending)
(use-plugin faces)
(use-plugin views)
(use-plugin modes)
(use-plugin files)

;;; Display
(use-plugin design-tokens)
(use-plugin inter)
(use-plugin jetbrains-mono)
(use-plugin icons)
(use-plugin codicons)
(use-plugin material-icons)
(use-plugin ui)
(use-plugin layout)
(use-plugin layout-split)
(use-plugin layout-tabs)
(use-plugin layout-float)
(use-plugin echo-area)
(use-plugin mode-icons)
(use-plugin status-line)
(use-plugin status-bar)
(use-plugin key-bar
  (config
    (tables:set! status-bar:segments key-bar:toggle (status-bar:right 40))))
(use-plugin repeat)
(use-plugin transient)
(use-plugin browse-url)

;;; Editing
(use-plugin kill-ring)
(use-plugin undo)
(use-plugin undo-log)
(use-plugin syntax)
(use-plugin indentation)
(use-plugin jump-history)
(use-plugin editing)
(use-plugin clipboard)
(use-plugin scratch)
(use-plugin command-line)

;;; Completion
(use-plugin minibuffer)
(use-plugin completion)
(use-plugin completion-list)
(use-plugin completion-popup)
(use-plugin completion-annotations)
(use-plugin file-picker)
(use-plugin buffer-picker)
(use-plugin command-picker)
(use-plugin dabbrev)
(use-plugin actions)

;;; Search
(use-plugin isearch)
(use-plugin replace)
(use-plugin occur)
(use-plugin line-picker)

;;; Navigation
(use-plugin recent-views)
(use-plugin flash)

;;; Files
(use-plugin auto-mode)
(use-plugin save-place)
(use-plugin file-icons)

;;; Programming
(use-plugin prog)
(use-plugin text)
(use-plugin show-paren)
(use-plugin electric-pair)
(use-plugin rainbow-delimiters)

;;; Languages
(use-plugin markdown)

;;; Scheme
(use-plugin chez-scheme)
(use-plugin eval)

;;; Help
(use-plugin help)
(use-plugin which-key)
