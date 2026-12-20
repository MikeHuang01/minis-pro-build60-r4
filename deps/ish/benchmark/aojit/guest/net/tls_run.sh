# usage: tls_run.sh <port> <rsa|ec> <client args...>
port=$1 kind=$2; shift 2
cd /tmp/aojit/net && rm -f server_$port.ready
python3 tls_server.py $port $kind & spid=$!
n=0; while [ ! -f server_$port.ready ] && [ $n -lt 300 ]; do sleep 0.1; n=$((n + 1)); done
if [ ! -f server_$port.ready ]; then
    echo "FAIL tls: server on port $port ($kind) did not start"
    kill $spid; wait $spid 2>/dev/null || true
    exit 1
fi
rc=0; python3 tls_client.py $port "$@" || rc=$?
kill $spid; wait $spid 2>/dev/null || true
exit $rc
