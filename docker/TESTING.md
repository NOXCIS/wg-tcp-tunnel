# WireGuard TCP Tunnel Handshake Performance Testing

This directory contains a comprehensive Docker-based testing system for measuring handshake performance of WireGuard and AmneziaWG with and without TCP tunneling.

## Overview

The test system measures the time it takes for the first handshake to occur in four different scenarios:

1. **WireGuard without TCP Tunneling** - Direct UDP connection
2. **WireGuard with TCP Tunneling** - UDP wrapped in TCP via wg-tcp-tunnel
3. **AmneziaWG without TCP Tunneling** - Direct UDP connection
4. **AmneziaWG with TCP Tunneling** - UDP wrapped in TCP via wg-tcp-tunnel

## Architecture

### Server Container
- Runs 3 WireGuard interfaces (wg1, wg2, wg3) on ports 51820-51822
- Runs 3 AmneziaWG interfaces (awg1, awg2, awg3) on ports 51830-51832
- Runs wg-tcp-tunnel servers for interfaces that need TCP tunneling:
  - wg2: TCP tunnel on port 51821
  - awg2: TCP tunnel on port 51831

### Client Containers
- **client-wg-no-tunnel**: Tests WireGuard without TCP tunneling (connects to wg1)
- **client-wg-tunnel**: Tests WireGuard with TCP tunneling (connects to wg2 via TCP)
- **client-awg-no-tunnel**: Tests AmneziaWG without TCP tunneling (connects to awg1)
- **client-awg-tunnel**: Tests AmneziaWG with TCP tunneling (connects to awg2 via TCP)

## Quick Start

### Run All Tests

```bash
cd /Users/nemo/Documents/Wiregate.org/wg-tcp-tunnel/docker
./scripts/test-runner.sh
```

This will:
1. Build all Docker containers
2. Start the server and all client containers
3. Measure handshake times for each scenario
4. Generate a markdown report in `RESULTS/test-results-*.md`

### Adjusting Test Durations

You can increase or decrease all test durations using the `TEST_DURATION_MULTIPLIER` environment variable:

```bash
# Double all test durations (60s handshake, 120s ping, etc.)
TEST_DURATION_MULTIPLIER=2.0 ./scripts/test-runner.sh

# Half all test durations (15s handshake, 30s ping, etc.)
TEST_DURATION_MULTIPLIER=0.5 ./scripts/test-runner.sh

# Triple all test durations (90s handshake, 180s ping, etc.)
TEST_DURATION_MULTIPLIER=3.0 ./scripts/test-runner.sh
```

The multiplier affects:
- **Handshake test duration** (base: 30 seconds)
- **Stress test iterations** (base: 100 cycles)
- **Stress test timeout per iteration** (base: 30 seconds)
- **Ping test duration** (base: 60 seconds)
- **Bandwidth test duration** (base: 10 seconds)

Default multiplier is `1.0` (no change).

### Manual Testing

#### Start Containers

```bash
cd /Users/nemo/Documents/Wiregate.org/wg-tcp-tunnel/docker
docker-compose up -d --build
```

#### Check Container Status

```bash
docker-compose ps
```

#### View Logs

```bash
# All containers
docker-compose logs -f

# Specific container
docker-compose logs -f server
docker-compose logs -f client-wg-no-tunnel
```

#### Run Individual Handshake Test

```bash
# Test WireGuard without tunnel
docker exec client-wg-no-tunnel /scripts/common/measure-handshake.sh wg1 30

# Test WireGuard with tunnel
docker exec client-wg-tunnel /scripts/common/measure-handshake.sh wg2 30

# Test AmneziaWG without tunnel
docker exec client-awg-no-tunnel /scripts/common/measure-handshake.sh awg1 30

# Test AmneziaWG with tunnel
docker exec client-awg-tunnel /scripts/common/measure-handshake.sh awg2 30
```

#### Stop Containers

```bash
docker-compose down
```

## Test Results

Results are saved in markdown format to:
```
wg-tcp-tunnel/docker/RESULTS/test-results-YYYYMMDD-HHMMSS.md
```

Each result file contains:
- Test configuration details
- Handshake times for each scenario
- Status (Success/Timeout)
- Summary and analysis

## Directory Structure

```
docker/
├── Dockerfile.server          # Server container definition
├── Dockerfile.client          # Client container definition
├── docker-compose.yml         # Orchestration configuration
├── scripts/
│   ├── server/
│   │   └── entrypoint.sh      # Server startup script
│   ├── client/
│   │   └── entrypoint.sh      # Client startup script
│   ├── common/
│   │   ├── generate-keys.sh   # Key generation utility
│   │   ├── generate-config.sh # Config generation utility
│   │   └── measure-handshake.sh # Handshake timing utility
│   └── test-runner.sh          # Main test orchestrator
├── RESULTS/                    # Test results directory (created automatically)
└── TESTING.md                  # This file
```

## Configuration

### Server Configuration

The server automatically:
- Generates keys for all interfaces
- Sets up WireGuard and AmneziaWG interfaces
- Starts wg-tcp-tunnel servers for tunneled interfaces
- Waits for client public keys and adds peers

### Client Configuration

Each client:
- Generates its own key pair
- Shares public key with server (via shared volume)
- Configures WireGuard/AmneziaWG interface
- Starts wg-tcp-tunnel client if needed
- Connects to the appropriate server interface

## Network Topology

```
┌─────────────────────────────────────────────────────────┐
│                    Server Container                      │
│                                                          │
│  wg1 (51820) ──────────┐                                 │
│  wg2 (51821) ── TCP ──┼── wg-tcp-tunnel ── UDP ── wg2  │
│  wg3 (51822)           │                                 │
│                       │                                 │
│  awg1 (51830) ────────┼─────────┐                      │
│  awg2 (51831) ── TCP ─┼── wg-tcp-tunnel ── UDP ── awg2 │
│  awg3 (51832)         │                                 │
└───────────────────────┼─────────────────────────────────┘
                        │
        ┌───────────────┼───────────────┐
        │               │               │
┌───────▼──────┐ ┌──────▼──────┐ ┌──────▼──────┐
│ client-wg-   │ │ client-wg-  │ │ client-awg- │
│ no-tunnel    │ │ tunnel      │ │ no-tunnel   │
└──────────────┘ └──────────────┘ └─────────────┘
```

## Troubleshooting

### Containers Won't Start

1. Check Docker is running: `docker ps`
2. Check for port conflicts: `netstat -an | grep -E '51820|51821|51830|51831'`
3. Check logs: `docker-compose logs`

### Handshake Timeout

1. Verify containers are running: `docker-compose ps`
2. Check interface status: `docker exec <container> wg show`
3. Check network connectivity: `docker exec <container> ping <server-ip>`
4. Check TCP tunnel: `docker exec <container> netstat -an | grep <tunnel-port>`

### Key Exchange Issues

1. Verify shared volume: `docker volume inspect wg-tcp-tunnel_wg-keys`
2. Check key files: `docker exec server ls -la /wg-keys`
3. Verify public keys are shared: `docker exec server cat /wg-keys/*.pub`

### Build Issues

1. Clean build: `docker-compose build --no-cache`
2. Check dependencies in Dockerfiles
3. Verify source code is accessible

## Performance Considerations

- Handshake times are measured from interface start to first successful handshake
- TCP tunneling adds overhead but enables connectivity in UDP-blocked networks
- Results may vary based on:
  - System load
  - Network conditions
  - Docker host performance
  - Container resource limits

## Advanced Usage

### Custom Test Configuration

Modify `docker-compose.yml` to change:
- Port numbers
- IP addresses
- Interface names
- Timeout values

### Extending Tests

Add new test scenarios by:
1. Adding new client service to `docker-compose.yml`
2. Updating server entrypoint to handle new interface
3. Adding scenario to test-runner.sh

## License

See main project LICENSE file.