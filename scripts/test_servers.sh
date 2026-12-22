#!/bin/sh
# Start or stop the servers used by the tests, using Podman or Docker.
#
# - 6399: standalone
# - 6400: standalone, TLS only, requiring a client certificate
# - 6401: standalone, requiring the password "secret"
# - build/test-servers/valkey.sock: same server as 6399
# - 7100-7105: cluster with three primary nodes and three replicas
#
# Usage: scripts/test_servers.sh start|stop
set -eu

name=glered-test-servers
image=docker.io/valkey/valkey:8-alpine
directory=$(cd "$(dirname "$0")/.." && pwd)/build/test-servers

if command -v podman >/dev/null; then
  engine=podman
else
  engine=docker
fi

stop() {
  $engine rm --force "$name" >/dev/null 2>&1 || true
}

certificates() {
  cd "$directory"
  openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=glered CA" \
    -keyout ca.key -out ca.crt
  for certificate in server client; do
    openssl req -newkey rsa:2048 -nodes -subj "/CN=$certificate" \
      -keyout $certificate.key -out $certificate.csr
    echo "subjectAltName=DNS:localhost" >$certificate.ext
    openssl x509 -req -in $certificate.csr -CA ca.crt -CAkey ca.key \
      -CAcreateserial -days 3650 -extfile $certificate.ext \
      -out $certificate.crt
  done
  chmod a+r ./*.key
}

start() {
  stop
  mkdir -p "$directory"
  if [ ! -f "$directory/client.crt" ]; then
    (certificates) >/dev/null 2>&1
  fi
  $engine run --detach --name "$name" --network host \
    --volume "$directory:/servers" --entrypoint sh "$image" -c '
      cd /tmp
      serve() {
        port=$1
        shift
        mkdir -p "$port"
        valkey-server --dir "/tmp/$port" --bind 127.0.0.1 --save "" \
          --enable-debug-command yes "$@" &
      }
      serve 6399 --port 6399 --unixsocket /servers/valkey.sock \
        --unixsocketperm 777
      serve 6400 --port 0 --tls-port 6400 --tls-ca-cert-file /servers/ca.crt \
        --tls-cert-file /servers/server.crt --tls-key-file /servers/server.key
      serve 6401 --port 6401 --requirepass secret
      nodes=""
      for port in 7100 7101 7102 7103 7104 7105; do
        serve $port --port $port --cluster-enabled yes --cluster-node-timeout 2000
        nodes="$nodes 127.0.0.1:$port"
      done
      sleep 1
      valkey-cli --cluster create $nodes --cluster-replicas 1 --cluster-yes
      wait
    ' >/dev/null

  attempts=60
  until $engine exec "$name" valkey-cli -p 7105 cluster info 2>/dev/null |
    grep -q cluster_state:ok &&
    [ "$($engine exec "$name" valkey-cli -p 7100 cluster slots | grep -c 710)" -eq 6 ]; do
    attempts=$((attempts - 1))
    if [ $attempts -eq 0 ]; then
      $engine logs "$name" >&2
      echo "error: the servers did not start" >&2
      exit 1
    fi
    sleep 1
  done
}

case ${1:-} in
start) start ;;
stop) stop ;;
*)
  echo "usage: $0 start|stop" >&2
  exit 2
  ;;
esac
