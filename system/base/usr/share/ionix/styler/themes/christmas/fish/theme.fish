# Ionix theme for fish: syntax colours, the completion pager, fzf, and the
# Linux console's palette. ionixtheme links this file into
# ~/.config/fish/conf.d/ionix-theme.fish; a theme switch replaces the link and
# shells started after it pick the new one up. conf.d runs before config.fish,
# so anything set there wins over this.

status is-interactive; or return

# Syntax highlighting
set -g fish_color_normal f7fbf8
set -g fish_color_command f2c46d
set -g fish_color_keyword e5484d
set -g fish_color_param e4eee8
set -g fish_color_option e4eee8
set -g fish_color_quote 2ecc71
set -g fish_color_redirection 48dbfb
set -g fish_color_end c0392b
set -g fish_color_operator 48dbfb
set -g fish_color_escape f39c12
set -g fish_color_error e74c3c
set -g fish_color_comment 6e8b78
set -g fish_color_autosuggestion 6e8b78
set -g fish_color_valid_path --underline
set -g fish_color_cancel e74c3c
set -g fish_color_selection --background=264233
set -g fish_color_search_match --background=264233
set -g fish_color_history_current --bold

# Prompt pieces (fish's own prompt; oh-my-posh draws its own)
set -g fish_color_cwd f2c46d
set -g fish_color_cwd_root e74c3c
set -g fish_color_user e5484d
set -g fish_color_host e4eee8
set -g fish_color_host_remote f39c12

# Completion pager
set -g fish_pager_color_prefix f2c46d --bold
set -g fish_pager_color_completion e4eee8
set -g fish_pager_color_description 6e8b78
set -g fish_pager_color_progress 08130f --background=c0392b
set -g fish_pager_color_selected_background --background=264233

# fzf, and everything built on it. bg:-1 keeps the terminal's background.
set -gx FZF_DEFAULT_OPTS "--color=fg:#e4eee8,bg:-1,hl:#f2c46d,fg+:#f7fbf8,bg+:#264233,hl+:#f2c46d,info:#6e8b78,prompt:#c0392b,pointer:#e5484d,marker:#2ecc71,spinner:#e5484d,header:#48dbfb,border:#355640"

# The Linux console (a plain getty: the desktop's spare VTs, or the server's
# fallback when kmscon cannot start) has a 16-colour palette of its own, set
# per VT with OSC P: slot in hex, then RRGGBB. Existing cells keep their old
# background, so a login clears the screen once to repaint it.
if test "$TERM" = linux
    printf '\e]P00f1f18\e]P1e74c3c\e]P22ecc71\e]P3f39c12'
    printf '\e]P45b9bd5\e]P5d6336c\e]P61abc9c\e]P7e4eee8'
    printf '\e]P81b3127\e]P9ff6b6b\e]PA55efc4\e]PBfeca57'
    printf '\e]PC8ec5f0\e]PDf783ac\e]PE48dbfb\e]PFf7fbf8'
    status is-login; and clear
end
