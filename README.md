# Enhanced Alloy Monitoring Stack

This project sets up a comprehensive monitoring stack using Grafana Alloy to collect metrics and logs, sending them to Mimir (metrics) and Loki (logs).

## Features

### Core Services
- **Mimir**: Metrics storage and querying (Prometheus-compatible API)
- **Loki**: Log aggregation and storage
- **Grafana**: Visualization platform
- **Tempo**: Traces storage
- **Redis**: Example service to monitor
- **Alloy**: Metrics/logs collection and forwarding

### Alloy Configurations

1. **alloy-docker-discovery**: Collects metrics and logs from Docker containers
2. **alloy-otlp**: Receives OTLP metrics, logs, and traces
3. **alloy-redis-exporter**: Collects Redis metrics
4. **alloy-unix-exporter**: Collects system metrics

### Enhanced Capabilities

The configuration now includes exporters for:
- Kafka metrics collection
- MongoDB metrics collection  
- MySQL metrics collection
- PostgreSQL metrics collection
- MinIO metrics scraping
- RabbitMQ metrics scraping

### Conditional Configuration System

Added a template-based configuration system with Go templates:
- `generate-alloy-configs.sh`: Bash script to generate Alloy configs based on service attributes
- Template syntax allows conditional blocks based on "agent-docker", "agent-postgres", etc. attributes
- Supports app, db, and mixed host types
- Auto-generates service-specific configurations

## Usage

### Basic Setup
```bash
docker-compose up -d
```

### Access Services
- Grafana: http://localhost:3000 (admin/admin)
- Mimir: http://localhost:9009
- Loki: http://localhost:3100
- Alloy UIs:
  - Docker Discovery: http://localhost:12346
  - OTLP: http://localhost:12347
  - Redis: http://localhost:12348
  - Unix: http://localhost:12345

### Generate Service-Specific Configurations
```bash
./generate-alloy-configs.sh -n MYAPP -t mixed -o ./configs
```

## Architecture

```
[Services with Docker/Kafka/MySQL/etc.] 
        ↓
    [Alloy Collectors]
        ↓
[Mimir (Metrics)] [Loki (Logs)]
        ↓
    [Grafana UI]
```
