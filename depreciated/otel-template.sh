#!/bin/bash
# deploy-otel-collector.sh

# GLOBAL CONFIGURATION
# Change these values as needed
MONITORING_HOST="monitoring-proxy"
ENVIRONMENT="prod"
COLLECTOR_VERSION="0.108.0"

set -e

# Default values
HOSTNAME=$(hostname)
SERVICE_NAMESPACE=""
HOST_TYPE=""
DOCKER_HOST_ALIAS="host.docker.internal"
CUSTOM_HOST_MAPPINGS=""
HTTP_CHECKS=""
VERBOSE=false
DRY_RUN=false

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

# Function to print usage
usage() {
    cat << EOF
Usage: $0 [OPTIONS]

Deploy OpenTelemetry Collector with minimal cardinality attributes

REQUIRED OPTIONS:
    -n, --service-namespace NS  Set service namespace (e.g., DASHBOARD)
    -t, --host-type TYPE        Set host type (app, db, mixed)

OPTIONAL OPTIONS:
    -a, --alias ALIAS           Docker host alias [default: host.docker.internal]
    -m, --map HOST:ALIAS        Custom host mapping (e.g., CUSTOM_SERVICE:host-gateway)
    -h, --http URL              Add HTTP check (e.g., http://app:8080/health)
    -v, --verbose               Enable verbose output
    -d, --dry-run               Generate config without deploying
    --help                      Show this help message

EXAMPLES:
    $0 -n DASHBOARD -t app -h http://app:8080/health
    $0 -n DASHBOARD -t db --dry-run
    $0 -n DASHBOARD -t mixed -m CUSTOM_SERVICE:host-gateway

EOF
}

# Parse command line arguments
while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--service-namespace)
            SERVICE_NAMESPACE="$2"
            shift 2
            ;;
        -t|--host-type)
            HOST_TYPE="$2"
            shift 2
            ;;
        -a|--alias)
            DOCKER_HOST_ALIAS="$2"
            shift 2
            ;;
        -m|--map)
            CUSTOM_HOST_MAPPINGS="$CUSTOM_HOST_MAPPINGS $2"
            shift 2
            ;;
        -h|--http)
            HTTP_CHECKS="$HTTP_CHECKS $2"
            shift 2
            ;;
        -v|--verbose)
            VERBOSE=true
            shift
            ;;
        -d|--dry-run)
            DRY_RUN=true
            shift
            ;;
        --help)
            usage
            exit 0
            ;;
        *)
            echo -e "${RED}Unknown option: $1${NC}"
            usage
            exit 1
            ;;
    esac
done

# Validation
if [ -z "$SERVICE_NAMESPACE" ]; then
    echo -e "${RED}Error: --service-namespace is required${NC}"
    usage
    exit 1
fi

if [ -z "$HOST_TYPE" ]; then
    echo -e "${RED}Error: --host-type is required (app, db, or mixed)${NC}"
    usage
    exit 1
fi

# Convert host type to uppercase for consistency
HOST_TYPE=$(echo "$HOST_TYPE" | tr '[:lower:]' '[:upper:]')

# Logging function
log() {
    local level=$1
    shift
    local message=$@
    local color=$NC
    
    case $level in
        "INFO") color=$BLUE ;;
        "SUCCESS") color=$GREEN ;;
        "WARNING") color=$YELLOW ;;
        "ERROR") color=$RED ;;
    esac
    
    echo -e "${color}[$level]${NC} $message" >&2
}

# Verbose logging
vlog() {
    if $VERBOSE; then
        log "DEBUG" "$@"
    fi
}

# Generate environment file
generate_env_file() {
    local otel_dir=$1
    
    cat > "$otel_dir/env" << EOF
# Auto-generated environment file
HOSTNAME=$HOSTNAME
ENVIRONMENT=$ENVIRONMENT
SERVICE_NAMESPACE=$SERVICE_NAMESPACE
HOST_TYPE=$HOST_TYPE
MONITORING_HOST=$MONITORING_HOST
DOCKER_HOST_ALIAS=$DOCKER_HOST_ALIAS

# Database credentials (set these in your environment)
MYSQL_USER=\${MYSQL_USER:-otel}
MYSQL_PASSWORD=\${MYSQL_PASSWORD:-otel}
POSTGRES_USER=\${POSTGRES_USER:-otel}
POSTGRES_PASSWORD=\${POSTGRES_PASSWORD:-otel}
MONGODB_USER=\${MONGODB_USER:-otel}
MONGODB_PASSWORD=\${MONGODB_PASSWORD:-otel}
REDIS_PASSWORD=\${REDIS_PASSWORD:-}
RABBITMQ_USER=\${RABBITMQ_USER:-guest}
RABBITMQ_PASSWORD=\${RABBITMQ_PASSWORD:-guest}
MINIO_ACCESS_KEY=\${MINIO_ACCESS_KEY:-minioadmin}
MINIO_SECRET_KEY=\${MINIO_SECRET_KEY:-minioadmin}
EOF
}

# Generate OTEL configuration
generate_otel_config() {
    local otel_dir=$1
    
    log "INFO" "Generating OTEL configuration..."
    
    cat > "$otel_dir/otel-collector-config.yaml" << EOF
receivers:
  otlp:
    protocols:
      grpc:
        endpoint: 0.0.0.0:4317
      http:
        endpoint: 0.0.0.0:4318

  hostmetrics:
    collection_interval: 30s
    scrapers:
      cpu: {}
      memory: {}
      disk: {}
      load: {}  # Provides uptime metrics
      filesystem: {}
      network: {}
      paging: {}
      processes: {}  # Process count metrics

EOF

    # Add Docker stats if available
    if command -v docker &> /dev/null; then
        cat >> "$otel_dir/otel-collector-config.yaml" << EOF
  docker_stats:
    endpoint: "unix:///var/run/docker.sock"
    collection_interval: 30s
    timeout: 5s
    containers:
      include: ["*"]
    metrics:
      container/restart_count: true

EOF
    fi

    # Add HTTP checks
    if [ -n "$HTTP_CHECKS" ]; then
        cat >> "$otel_dir/otel-collector-config.yaml" << EOF
  httpcheck:
    endpoints:
EOF
        for check in $HTTP_CHECKS; do
            cat >> "$otel_dir/otel-collector-config.yaml" << EOF
      - endpoint: "$check"
        method: GET
        collection_interval: 30s
EOF
        done
        echo "" >> "$otel_dir/otel-collector-config.yaml"
    fi

    # Add database receivers (using logical host names)
    add_database_receivers "$otel_dir"
    
    # Add processors and exporters
    add_processors_exporters "$otel_dir"
}

# Add database receivers using logical host names
add_database_receivers() {
    local otel_dir=$1
    
    cat >> "$otel_dir/otel-collector-config.yaml" << EOF
  mysql:
    endpoint: "${SERVICE_NAMESPACE}_DB:3306"
    username: "\${MYSQL_USER}"
    password: "\${MYSQL_PASSWORD}"
    collection_interval: 30s

  postgresql:
    endpoint: "${SERVICE_NAMESPACE}_DB:5432"
    username: "\${POSTGRES_USER}"
    password: "\${POSTGRES_PASSWORD}"
    collection_interval: 30s

  mongodb:
    endpoint: "mongodb://\${MONGODB_USER}:\${MONGODB_PASSWORD}@${SERVICE_NAMESPACE}_DB:27017"
    collection_interval: 30s

  redis:
    endpoint: "${SERVICE_NAMESPACE}_DB:6379"
    password: "\${REDIS_PASSWORD}"
    collection_interval: 30s

  prometheus/rabbitmq:
    config:
      scrape_configs:
        - job_name: 'rabbitmq'
          static_configs:
            - targets: ['${SERVICE_NAMESPACE}_DB:15692']
          metrics_path: '/metrics'
          scrape_interval: 30s

  prometheus/minio:
    config:
      scrape_configs:
        - job_name: 'minio'
          static_configs:
            - targets: ['${SERVICE_NAMESPACE}_DB:9000']
          metrics_path: '/minio/v2/metrics/cluster'
          scrape_interval: 30s

EOF
}

# Add processors and exporters
add_processors_exporters() {
    local otel_dir=$1
    
    cat >> "$otel_dir/otel-collector-config.yaml" << EOF
processors:
  batch:
    timeout: 5s
    send_batch_size: 1000
  memory_limiter:
    check_interval: 2s
    limit_mib: 1000
    spike_limit_mib: 200

  resource/common:
    attributes:
      - key: environment
        value: "$ENVIRONMENT"
        action: upsert
      - key: service.namespace
        value: "${SERVICE_NAMESPACE^^}"  # UPPERCASE as requested
        action: upsert
      - key: service.instance
        value: "${HOST_TYPE^^}"         # UPPERCASE as requested
        action: upsert

exporters:
  otlp/proxy:
    endpoint: "${MONITORING_HOST}:4317"
    tls:
      insecure: true
  logging:
    loglevel: warn

service:
  pipelines:
    metrics/host:
      receivers: [hostmetrics]
      processors: [resource/common, batch]
      exporters: [otlp/proxy, logging]
    
    metrics/otlp:
      receivers: [otlp]
      processors: [batch]
      exporters: [otlp/proxy, logging]
    
    logs/otlp:
      receivers: [otlp]
      processors: [batch]
      exporters: [otlp/proxy]

EOF

    # Add Docker pipeline
    if command -v docker &> /dev/null; then
        cat >> "$otel_dir/otel-collector-config.yaml" << EOF
    metrics/docker:
      receivers: [docker_stats]
      processors: [resource/common, batch]
      exporters: [otlp/proxy, logging]
    
EOF
    fi

    # Add HTTP check pipeline
    if [ -n "$HTTP_CHECKS" ]; then
        cat >> "$otel_dir/otel-collector-config.yaml" << EOF
    metrics/http:
      receivers: [httpcheck]
      processors: [resource/common, batch]
      exporters: [otlp/proxy, logging]
    
EOF
    fi

    # Database metrics pipeline (all DB metrics go through same pipeline)
    cat >> "$otel_dir/otel-collector-config.yaml" << EOF
    metrics/databases:
      receivers: [mysql, postgresql, mongodb, redis, prometheus/rabbitmq, prometheus/minio]
      processors: [resource/common, batch]
      exporters: [otlp/proxy, logging]

EOF
}

# Generate Docker Compose file
generate_docker_compose() {
    local otel_dir=$1
    
    # Determine logical host names based on host type
    local APP_HOST="${SERVICE_NAMESPACE}_APP"
    local DB_HOST="${SERVICE_NAMESPACE}_DB"
    
    # Build extra_hosts entries
    local EXTRA_HOSTS="MONITORING_HOST:host-gateway"
    
    # Add logical host mappings based on host type
    if [[ "$HOST_TYPE" == "APP" || "$HOST_TYPE" == "MIXED" ]]; then
        EXTRA_HOSTS="$EXTRA_HOSTS $APP_HOST:host-gateway"
    fi
    
    if [[ "$HOST_TYPE" == "DB" || "$HOST_TYPE" == "MIXED" ]]; then
        EXTRA_HOSTS="$EXTRA_HOSTS $DB_HOST:host-gateway"
    fi
    
    # Add custom mappings
    for mapping in $CUSTOM_HOST_MAPPINGS; do
        EXTRA_HOSTS="$EXTRA_HOSTS $mapping"
    done
    
    cat > "$otel_dir/docker-compose.yaml" << EOF
version: '3.8'
services:
  otel-collector:
    image: otel/opentelemetry-collector-contrib:$COLLECTOR_VERSION
    command: ["--config=/etc/otel-collector-config.yaml"]
    volumes:
      - ./otel-collector-config.yaml:/etc/otel-collector-config.yaml
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - /:/hostfs:ro
    env_file:
      - env
    networks:
      default:
        aliases:
          - ${SERVICE_NAMESPACE}_APP
          - ${SERVICE_NAMESPACE}_DB
    extra_hosts:
EOF

    # Add extra_hosts entries
    for host in $EXTRA_HOSTS; do
        echo "      - \"$host\"" >> "$otel_dir/docker-compose.yaml"
    done
    
    cat >> "$otel_dir/docker-compose.yaml" << EOF
    ports:
      - "4317:4317"
      - "4318:4318"
    restart: unless-stopped
    healthcheck:
      test: ["CMD", "wget", "--spider", "http://localhost:13133/health"]
      interval: 30s
      timeout: 10s
      retries: 3

networks:
  default:
    name: ${SERVICE_NAMESPACE}_network
EOF
}

# Main execution
main() {
    log "INFO" "Starting OTEL Collector deployment on $HOSTNAME"
    log "INFO" "Service namespace: $SERVICE_NAMESPACE"
    log "INFO" "Host type: $HOST_TYPE"
    log "INFO" "Environment: $ENVIRONMENT"
    
    if [ -n "$CUSTOM_HOST_MAPPINGS" ]; then
        log "INFO" "Custom host mappings: $CUSTOM_HOST_MAPPINGS"
    fi
    if [ -n "$HTTP_CHECKS" ]; then
        log "INFO" "HTTP checks: $HTTP_CHECKS"
    fi
    
    # Create directory
    local OTEL_DIR="${PWD}/otel-collector"
    mkdir -p "$OTEL_DIR"
    log "INFO" "Working directory: $OTEL_DIR"
    
    # Generate files
    generate_env_file "$OTEL_DIR"
    generate_otel_config "$OTEL_DIR"
    generate_docker_compose "$OTEL_DIR"
    
    log "SUCCESS" "Configuration generated successfully"
    
    if $DRY_RUN; then
        log "INFO" "Dry run completed - check files in $OTEL_DIR/"
        echo "Generated files:"
        ls -la "$OTEL_DIR/"
        exit 0
    fi
    
    # Deploy
    log "INFO" "Deploying OTEL Collector..."
    cd "$OTEL_DIR" && docker-compose up -d
    
    # Check deployment
    if docker ps | grep -q otel-collector; then
        log "SUCCESS" "OTEL Collector deployed successfully!"
        log "INFO" "Config files: $OTEL_DIR/"
        log "INFO" "Logs: docker logs -f $(docker ps -f name=otel-collector -q)"
    else
        log "ERROR" "Failed to deploy OTEL Collector"
        exit 1
    fi
}

# Run main function
main "$@"