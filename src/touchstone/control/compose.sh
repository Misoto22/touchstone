# Brings the images of some services up to date with docker compose, and back where that fails.
# Given: folder, file, name of the variable with the tag, tag, address that has to answer, seconds
# to wait, and the services. It says where it is in lines that begin with `@`.
PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
folder=$1 file=$2 name=$3 tag=$4 url=$5 patience=$6
shift 6
cd -- "$folder" || { echo '@ failed the folder is not there'; exit 1; }

compose() { docker compose -f "$file" "$@"; }
up() { compose up -d --no-build --wait --wait-timeout "$patience" "$@"; }
answers() { [ -z "$url" ] || curl -fsS -o /dev/null -m 10 --retry 8 --retry-delay 3 --retry-all-errors -- "$url"; }
# The image of each container that runs now, and by which name it was asked for.
running() {
  for each in $(compose ps -q "$@"); do docker inspect -f '{{.Image}} {{.Config.Image}}' "$each"; done
}
# The tag that ran before, of the image that has the new one.
earlier() {
  compose config --images | while read -r new; do
    case $new in *":$tag") ;; *) continue ;; esac
    printf '%s\n' "$before" | while read -r _ old; do
      case $old in "${new%:*}:"*) echo "${old##*:}" ;; esac
    done
  done | head -1
}

[ -z "$name" ] || export "$name=$tag"
before=$(running "$@")
echo '@ pull'
# Nothing has changed yet where this fails.
compose pull "$@" || { echo '@ failed the image could not be pulled'; exit 1; }
echo '@ up'
if up "$@" && echo '@ check' && answers; then echo '@ done'; exit 0; fi

[ -n "$before" ] || { echo '@ failed it does not run, and nothing ran before'; exit 1; }
echo '@ back'
printf '%s\n' "$before" | while read -r image old; do
  # One that is called by what is in it needs no name.
  case $old in *@*) ;; *) docker tag "$image" "$old" ;; esac
done
if [ -n "$name" ]; then
  old=$(earlier)
  [ -n "$old" ] || { echo '@ failed it does not run, and the earlier version is not known'; exit 1; }
  export "$name=$old"
fi
if up --pull never "$@" && answers; then echo '@ returned'; else echo '@ failed it does not run, and the earlier one does not either'; fi
exit 1
