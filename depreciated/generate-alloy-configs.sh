#!/bin/bash
# generate-alloy-configs.sh - Script to generate Alloy configurations based on templates and service attributes

set -e

# Default values
SERVICE_NAMESPACE="default"
HOST_TYPE="mixed"
OUTPUT_DIR="./generated_configs"
VERBOSE=false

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

Generate Alloy configurations with conditional blocks based on service attributes

OPTIONS:
    -n, --service-namespace NS  Set service namespace (default: default)
    -t, --host-type TYPE        Set host type (app, db, mixed) (default: mixed)
    -o, --output DIR           Output directory (default: ./generated_configs)
    -v, --verbose              Enable verbose output
    --help                     Show this help message

EXAMPLES:
    $0 -n MYAPP -t mixed -o ./configs
    $0 -n DATABASE -t db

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
        -o|--output)
            OUTPUT_DIR="$2"
            shift 2
            ;;
        -v|--verbose)
            VERBOSE=true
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

    if $VERBOSE; then
        echo -e "${color}[$level]${NC} $message" >&2
    fi
}

# Create output directory
mkdir -p "$OUTPUT_DIR"

# Generate Alloy configuration templates with conditional blocks
generate_alloy_template() {
    local template_file="$OUTPUT_DIR/alloy-template.tmpl"

    log "INFO" "Generating Alloy configuration template with conditional blocks..."

    cat > "$template_file" << 'EOF'
// Dynamic Alloy configuration template with conditional blocks based on attributes

{{- if eq .AgentType "docker" -}}
// Docker container discovery and metrics collection
discovery.docker "local" {
  host = "unix:///var/run/docker.sock"
  refresh_interval = "60s"
}

prometheus.scrape "docker" {
  targets    = discovery.docker.local.targets
  forward_to = [prometheus.relabel.docker.receiver]
  scrape_interval = "15s"
}

prometheus.relabel "docker" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "docker_$1"
  }
}

// Docker log collection
loki.source.docker "default" {
  host = "unix:///var/run/docker.sock"
  targets = discovery.docker.local.targets
  forward_to = [loki.relabel.docker.receiver]

  relabel_rules = [
    {
      source_labels = ["__meta_docker_container_name"],
      target_label  = "container",
      replacement   = "${1}",
    },
    {
      source_labels = ["__meta_docker_container_image"],
      target_label  = "image",
    },
    {
      source_labels = ["__meta_docker_container_id"],
      target_label  = "container_id",
    },
  ]
}

loki.relabel "docker" {
  forward_to = [loki.write.loki.receiver]

  rule {
    source_labels = ["__meta_docker_container_name"]
    target_label  = "container"
    replacement   = "${1}"
  }

  rule {
    source_labels = ["__meta_docker_container_image"]
    target_label  = "image"
  }

  rule {
    source_labels = ["__meta_docker_container_id"]
    target_label  = "container_id"
  }
}
{{- end }}

{{- if eq .AgentType "postgres" -}}
// PostgreSQL exporter with metrics collection
prometheus.exporter.postgres "default" {
  data_source_names = ["postgresql://otel:otel@{{ .ServiceNamespace }}_DB:5432/postgres?sslmode=disable"]
  disable_settings_metrics = false
  include_database = ["*"]
  exclude_database = ["template0", "template1"]
  include_exporter_database = true
  auto_discover_databases = true
  exclude_databases = ["template0", "template1"]
}

prometheus.relabel "postgres" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "postgres_$1"
  }
}
{{- end }}

{{- if eq .AgentType "mysql" -}}
// MySQL exporter with metrics collection
prometheus.exporter.mysql "default" {
  data_source_names = ["otel:otel@(mysql:3306)/"]
  enable = [
    "collect.auto_increment.columns",
    "collect.binlog_size",
    "collect.engine_innodb_status",
    "collect.engine_tokudb_status",
    "collect.global_status",
    "collect.global_variables",
    "collect.info_schema.clientstats",
    "collect.info_schema.innodb_metrics",
    "collect.info_schema.plugins",
    "collect.info_schema.processlist",
    "collect.info_schema.processlist.limit",
    "collect.info_schema.tables",
    "collect.info_schema.tablestats",
    "collect.info_schema.userstats",
    "collect.perf_schema.eventsstatements",
    "collect.perf_schema.eventswaits",
    "collect.perf_schema.file_events",
    "collect.perf_schema.file_instances",
    "collect.perf_schema.indexiowaits",
    "collect.perf_schema.tableiowaits",
    "collect.perf_schema.tablelocks",
    "collect.slave_status",
  ]
}

prometheus.relabel "mysql" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "mysql_$1"
  }
}
{{- end }}

{{- if eq .AgentType "mongodb" -}}
// MongoDB exporter with metrics collection
prometheus.exporter.mongodb "default" {
  // Connection string for MongoDB
  connection_string = "mongodb://otel:otel@{{ .ServiceNamespace }}_DB:27017"
  // Collect all available metrics
  collect = [
    "diagnosticdata",
    "replicasetstatus",
    "dbstats",
    "topmetrics",
    "indexstats",
    "collstats"
  ]
}

prometheus.relabel "mongodb" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "mongodb_$1"
  }
}
{{- end }}

{{- if eq .AgentType "kafka" -}}
// Kafka exporter with metrics collection
prometheus.exporter.kafka "default" {
  // Kafka broker addresses
  kafka_uris = ["{{ .ServiceNamespace }}_KAFKA:9092"]
  // Topics to include/exclude
  topic_regexps = [".*"]
  topic_exclude_regexps = ["^__.*"]
  // Consumer group settings
  consumer_group_regexps = [".*"]
  consumer_group_exclude_regexps = ["^console-consumer-.*"]
  // Metadata refresh interval
  metadata_refresh_interval = "1m"
  // Whether to use TLS
  use_tls = false
  // Whether to skip TLS verification
  tls_insecure_skip_verify = false
}

prometheus.relabel "kafka" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "kafka_$1"
  }
}
{{- end }}

{{- if eq .AgentType "minio" -}}
// MinIO metrics scraping
prometheus.scrape "minio" {
  targets = ["{{ .ServiceNamespace }}_MINIO:9000"]
  forward_to = [prometheus.relabel.minio.receiver]
  scrape_interval = "30s"
  metrics_path = "/minio/v2/metrics/cluster"
}

prometheus.relabel "minio" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "minio_$1"
  }
}
{{- end }}

{{- if eq .AgentType "rabbitmq" -}}
// RabbitMQ metrics scraping
prometheus.scrape "rabbitmq" {
  targets = ["{{ .ServiceNamespace }}_RABBITMQ:15692"]
  forward_to = [prometheus.relabel.rabbitmq.receiver]
  scrape_interval = "30s"
  metrics_path = "/metrics"
}

prometheus.relabel "rabbitmq" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(.+)"
    target_label  = "__name__"
    replacement   = "rabbitmq_$1"
  }
}
{{- end }}

{{- if or (eq .AgentType "app") (eq .AgentType "mixed") -}}
// Unix system metrics (for app and mixed types)
prometheus.exporter.unix "default" {
  procfs_path = "/host/proc"
  sysfs_path  = "/host/sys"
  rootfs_path = "/host/rootfs"
}

prometheus.relabel "unix" {
  forward_to = [prometheus.remote_write.mimir.receiver]

  rule {
    source_labels = ["__name__"]
    regex         = "^(node_|process_|go_).+"
    target_label  = "__name__"
    replacement   = "unix_$1"
  }
}
{{- end }}

// Common remote write configuration to Mimir
prometheus.remote_write "mimir" {
  endpoint {
    url = "http://mimir:8080/api/v1/push"

    basic_auth {
      username = "prometheus"
      password = "password"
    }

    queue_config {
      capacity             = 10000
      max_shards         = 200
      min_shards         = 1
      max_samples_per_send = 2000
      batch_send_deadline  = "5s"
      min_backoff        = "30ms"
      max_backoff        = "5s"
      retry_on_http_429  = true
    }

    metadata_config {
      send         = true
      send_interval = "1m"
    }
  }
}

// Common Loki write configuration
loki.write "loki" {
  endpoint {
    url = "http://loki:3100/loki/api/v1/push"
  }

  external_labels = {
    "cluster" = "local",
    "instance" = constants.hostname,
  }
}
EOF

    log "SUCCESS" "Alloy template generated: $template_file"
}

# Generate configuration for a specific service type
generate_config() {
    local service_type=$1
    local output_file="$OUTPUT_DIR/alloy-$service_type.alloy"

    log "INFO" "Generating configuration for $service_type agents..."

    # Create a temporary script to simulate Go template processing
    # In a real implementation, we would use go template processing
    temp_script="$OUTPUT_DIR/temp_replace.sh"
    cat > "$temp_script" << SCRIPT_EOF
#!/bin/bash
# Temporary template replacement script
input_file="\$1"
output_file="\$2"
service_type="\$3"
namespace="\$4"

# Copy the template
cp "\$input_file" "\$output_file"

# Replace the template variables with the service type and namespace
sed -i "s/{{ .AgentType }}/\$service_type/g" "\$output_file"
sed -i "s/{{ .ServiceNamespace }}/\$namespace/g" "\$output_file"
SCRIPT_EOF
    chmod +x "$temp_script"

    # Call the temporary script
    "$temp_script" "$OUTPUT_DIR/alloy-template.tmpl" "$output_file" "$service_type" "$SERVICE_NAMESPACE"
    rm "$temp_script"

    log "SUCCESS" "Configuration generated: $output_file"
}

# Generate the template
generate_alloy_template

# Generate configurations based on host type
case $HOST_TYPE in
    "app")
        generate_config "docker" "docker"
        generate_config "app" "app"
        ;;
    "db")
        generate_config "postgres" "postgres"
        generate_config "mysql" "mysql"
        generate_config "mongodb" "mongodb"
        ;;
    "mixed")
        generate_config "docker" "docker"
        generate_config "postgres" "postgres"
        generate_config "mysql" "mysql"
        generate_config "mongodb" "mongodb"
        generate_config "kafka" "kafka"
        generate_config "minio" "minio"
        generate_config "rabbitmq" "rabbitmq"
        generate_config "app" "app"
        ;;
    *)
        log "ERROR" "Invalid host type: $HOST_TYPE"
        exit 1
        ;;
esac

log "SUCCESS" "All configurations generated in $OUTPUT_DIR/"