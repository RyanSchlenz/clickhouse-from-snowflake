# Source this: points the docker CLI at the dedicated Colima profile "ch"
# without touching the default Docker config or context.
export PATH="/opt/homebrew/bin:$PATH"
export DOCKER_CONFIG="$HOME/.colima/ch-docker-config"
export DOCKER_HOST="unix://$HOME/.colima/ch/docker.sock"
ch() { docker exec -i clickhouse clickhouse-client "$@"; }
