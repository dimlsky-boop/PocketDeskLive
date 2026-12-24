#!/bin/zsh
set -eu
cd -- "${0:A:h}"
./pocketdesk help
echo
echo '已进入项目目录。先打开 PocketDesk513.app，再输入 ./pocketdesk list'
exec /bin/zsh -i
