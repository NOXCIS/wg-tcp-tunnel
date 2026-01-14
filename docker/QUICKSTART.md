# Quick Start Guide

## Run Tests

```bash
cd /Users/nemo/Documents/Wiregate.org/wg-tcp-tunnel/docker
./scripts/test-runner.sh
```

## Manual Commands

### Start Containers
```bash
docker-compose up -d --build
```

### View Logs
```bash
docker-compose logs -f
```

### Stop Containers
```bash
docker-compose down
```

### Check Results
```bash
ls -la RESULTS/
cat RESULTS/test-results-*.md
```

## Test Scenarios

1. **WireGuard without TCP Tunneling** - Direct UDP
2. **WireGuard with TCP Tunneling** - UDP over TCP
3. **AmneziaWG without TCP Tunneling** - Direct UDP
4. **AmneziaWG with TCP Tunneling** - UDP over TCP

Results are saved in markdown format to `RESULTS/` directory.