#!/usr/bin/env bash
# 당번노트 저장 공간을 저절로 만듭니다(2026-12-23 사용자 요청 "이거 너가 자동으로 진행해줘"). setup.html의 1~4단계를 대신합니다.
# 구글 웹사이트의 명령 창(Cloud Shell)에 이 한 줄을 붙여 넣어 씁니다. 여러 번 해도 괜찮습니다.
#   bash <(curl -fsSL https://raw.githubusercontent.com/minseok3773/artcraft/main/setup.sh) <프로젝트 이름>
# 하는 일: 무료 프로젝트 → 데이터베이스(Firestore Standard, 서울, 실수로 지우기 막음) → 규칙(firestore.rules) → 확인. 결제는 등록하지 않습니다.
set -u
FROM=https://raw.githubusercontent.com/minseok3773/artcraft/main
ID=${1:-}
DIR=$(mktemp -d)
LOG=$DIR/log
: >"$LOG"
trap 'rm -rf "$DIR"' EXIT

step() { printf '\n\033[1;35m%s\033[0m\n' "$1"; }
# stop 까닭 [again]: 까닭을 알리고 끝냅니다. again이면 스스로 다시 해 볼 수 있는 경우입니다.
stop() {
  printf '\n\033[1;31m멈췄습니다. %s\033[0m\n' "$1"
  if [ -s "$LOG" ]; then
    echo '--- 구글의 답 ---'
    tail -n 15 "$LOG" | cut -c1-400
    echo '-----------------'
  fi
  [ $# -gt 1 ] && printf '그래도 안 되면 '
  echo '이 화면을 캡처해 클로드 대화창에 붙여 넣어 주세요.'
  exit 1
}
# 방금 만든 것이 구글 안에 퍼지는 데 시간이 걸려, 안 되면 10초 쉬었다 다시 합니다(again 횟수 할일...).
again() {
  local n=$1 i
  shift
  for ((i = 1; ; i++)); do
    if "$@" >"$LOG" 2>&1; then return 0; fi
    if grep -qi 'billing' "$LOG"; then stop '구글이 결제 등록을 요구했습니다. 결제는 등록하지 마세요.'; fi
    if ((i >= n)); then return 1; fi
    printf '.'
    sleep 10
  done
}

[[ $ID =~ ^[a-z][a-z0-9-]{4,28}[a-z0-9]$ ]] || stop '프로젝트 이름이 빠졌습니다. 대화창에 있는 한 줄을 처음부터 끝까지 복사해 다시 붙여 넣어 주세요.' again
command -v gcloud >/dev/null || stop '이 줄은 구글 Cloud Shell 창에 붙여 넣어야 합니다.' again

step "당번노트 저장 공간을 만듭니다: $ID"
echo '‘Cloud Shell 승인’ 창이 뜨면 [승인]을 눌러 주세요.'
gcloud auth print-access-token >/dev/null 2>"$LOG" || stop '구글의 승인을 받지 못했습니다. 같은 줄을 다시 붙여 넣고, 승인 창에서 [승인]을 눌러 주세요.' again

step '1/4 프로젝트 만들기'
project() { gcloud projects describe "$ID" --quiet; }
if ! project >"$LOG" 2>&1; then
  # 만들어 놓고도 뒤따르는 일 때문에 안 됐다고 할 수 있어, 있는지 한 번 더 봅니다.
  if ! gcloud projects create "$ID" --name=dutynote --quiet >"$LOG" 2>&1 && ! project >/dev/null 2>&1; then
    if grep -qiE 'terms of service|\bTOS\b' "$LOG"; then
      : >"$LOG"
      stop '구글 클라우드 약관에 먼저 동의하셔야 합니다. https://console.cloud.google.com/ 을 열어 약관을 읽고 동의한 뒤, 같은 줄을 다시 붙여 넣어 주세요.' again
    fi
    stop '프로젝트를 만들지 못했습니다.'
  fi
fi
echo '됐습니다.'

step '2/4 데이터베이스 만들기(서울)'
again 12 gcloud services enable firestore.googleapis.com firebaserules.googleapis.com --project="$ID" --quiet || stop '구글의 저장 기능을 켜지 못했습니다.'
database() {
  if gcloud firestore databases describe --database='(default)' --project="$ID" --quiet; then return 0; fi
  gcloud firestore databases create --database='(default)' --location=asia-northeast3 --edition=standard --type=firestore-native --delete-protection --project="$ID" --quiet
}
again 12 database || stop '데이터베이스를 만들지 못했습니다.'
echo '됐습니다.'

step '3/4 규칙 올리기'
curl -fsSL --max-time 60 "$FROM/firestore.rules" -o "$DIR/rules" 2>"$LOG" && grep -q 'match /setup/room' "$DIR/rules" || stop '규칙 파일을 불러오지 못했습니다.'
python3 -c 'import json,sys;print(json.dumps({"source":{"files":[{"name":"firestore.rules","content":open(sys.argv[1],encoding="utf-8").read()}]}}))' "$DIR/rules" >"$DIR/body" 2>"$LOG" || stop '규칙 파일을 읽지 못했습니다.'
rules() {
  curl -sS --fail-with-body --max-time 60 -X "$1" -H "authorization: Bearer $(gcloud auth print-access-token)" -H "x-goog-user-project: $ID" \
    -H 'content-type: application/json' --data-binary "$3" "https://firebaserules.googleapis.com/v1/projects/$ID/$2"
}
release() {
  local set one
  if ! rules POST rulesets "@$DIR/body" >"$DIR/set"; then
    cat "$DIR/set"
    return 1
  fi
  set=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["name"])' "$DIR/set") || return 1
  one="{\"name\":\"projects/$ID/releases/cloud.firestore\",\"rulesetName\":\"$set\"}"
  rules PATCH releases/cloud.firestore "{\"release\":$one}" || rules POST releases "$one"
}
again 12 release || stop '규칙을 올리지 못했습니다.'
echo '됐습니다.'

step '4/4 잘 됐는지 확인하기'
# 모르는 화면이 물었을 때 방 번호는 규칙이 막고(403), 비밀번호를 정했다는 표시는 아직 없다고(404) 나와야 합니다. 이미 쓰고 있으면 표시가 읽힙니다.
look() { curl -gsS --max-time 20 "https://firestore.googleapis.com/v1/projects/$ID/databases/(default)/documents/setup/$1"; }
check() {
  local room made
  room=$(look room)
  made=$(look made)
  echo "$room" "$made"
  [[ $room == *'insufficient permissions'* && $made == *'/setup/made'* ]]
}
again 20 check || stop '저장 공간은 만들었지만 아직 열리지 않습니다. 조금 뒤 같은 줄을 다시 붙여 넣어 주세요.' again
echo '됐습니다.'

printf '\n\033[1;32m모두 끝났습니다.\033[0m 저장 공간 이름: %s\n이 창은 닫으셔도 됩니다. 클로드 대화창으로 돌아가 “했어요”라고 적어 주세요.\n' "$ID"
