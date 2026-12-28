set -gx OMARCHY_PATH $HOME/omarchy-src
fish_add_path -g $HOME/.local/bin $HOME/.local/share/omarchy-fedora/bin $OMARCHY_PATH/bin
set -g fish_greeting
if status is-interactive
    starship init fish | source
    zoxide init fish --cmd z | source
    fzf --fish | source
    alias ls 'eza -lh --group-directories-first --icons=auto'
    alias lsa 'ls -a'
    alias lt 'eza --tree --level=2 --long --icons --git'
    alias lta 'lt -a'
    alias ff "fzf --preview 'bat --style=numbers --color=always {}'"
    alias .. 'cd ..'
    alias ... 'cd ../..'
    alias o omarchy
    alias g git
    alias gcm 'git commit -m'
    alias gcam 'git commit -a -m'
    function cd
        if test (count $argv) -eq 0
            builtin cd ~
        else if test -d $argv[1]
            builtin cd $argv[1]
        else
            z $argv
        end
    end
end

fastfetch
