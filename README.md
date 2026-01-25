<!--
SPDX-FileCopyrightText: 2023-2025 Arkadiusz Bokowy and contributors
SPDX-License-Identifier: MIT
-->

# WireGuard TCP tunneling

[![REUSE status](https://api.reuse.software/badge/github.com/arkq/wg-tcp-tunnel)](https://api.reuse.software/info/github.com/arkq/wg-tcp-tunnel)

## About

This project is a simple UDP-over-TCP tunneling. The main purpose of it is to
allow [WireGuard](https://www.wireguard.com/) to work over TCP.

```mermaid
flowchart RL
  subgraph "Peer B (client)"
    A[WireGuard] <--UDP--> B[TCP2UDP]
  end
  B --TCP--> C
  subgraph "Peer A (server)"
    C[UDP2TCP] <--UDP--> D[WireGuard]
  end
```

## Installation

### Dependencies

This project is based on [Boost.Asio](https://www.boost.org/), so in order to
build it you need to have Boost installed. Also, you need to have CMake and a
C++ compiler that supports C++17.

On Debian-based systems all dependencies can be installed by running:

```sh
sudo apt install \
  libboost-dev libboost-log-dev libboost-program-options-dev libssl-dev \
  cmake g++
```

On [Termux](https://termux.dev/), one can get all dependencies by running:

```sh
pkg install \
  boost boost-headers openssl \
  cmake clang
```

### Building

```sh
cmake -S . -B build \
  -DCMAKE_BUILD_TYPE=Release \
  -DENABLE_RUNIT=ON \
  -DWGTT_RUNIT_ARGS="-U 127.0.0.1:51820 --ngrok-dst-tcp-endpoint uri=tcp:.*" \
  -DENABLE_SYSTEMD=ON \
  -DWGTT_SYSTEMD_ARGS="-v -T 0.0.0.0:51820 -u 127.0.0.1:51820" \
  -DENABLE_WEBSOCKET=ON \
  -DENABLE_NGROK=ON
cmake --build build
sudo cmake --install build
```

## Usage

### Command-Line Options

| Option | Short | Description |
|--------|-------|-------------|
| `--help` | `-h` | Print help message and exit |
| `--version` | `-V` | Print version and exit |
| `--verbose` | `-v` | Increase verbosity level (can be used multiple times) |
| `--quiet` | `-q` | Decrease verbosity level (can be used multiple times) |
| `--src-tcp` | `-T` | Source TCP address and port (server mode) |
| `--dst-udp` | `-u` | Destination UDP address and port (can be specified multiple times for routing mode) |
| `--src-udp` | `-U` | Source UDP address and port (client mode) |
| `--dst-tcp` | `-t` | Destination TCP address and port (client mode) |
| `--tcp-keep-alive` | | Enable TCP keep-alive with optional idle time in seconds (default: 120) |
| `--max-connections` | | Maximum concurrent TCP connections per UDP source (default: 100) |
| `--routing-id` | `-r` | Routing ID (2-byte big-endian UDP port) for routing mode |

#### TLS/SSL Options (requires `-DENABLE_TLS=ON`)

| Option | Description |
|--------|-------------|
| `--tls` or `-S` | Enable TLS/SSL encryption |
| `--tls-cert` | Server certificate file path (PEM format, required for server) |
| `--tls-key` | Server private key file path (PEM format, required for server) |
| `--tls-ca` | CA certificate file path for verification (PEM format) |
| `--tls-no-verify` | Disable certificate verification |
| `--tls-allow-self-signed` | Allow self-signed certificates |
| `--tls-skip-verification` | Skip all certificate verification (insecure, testing only) |

#### WebSocket Options (requires `-DENABLE_WEBSOCKET=ON`)

| Option | Short | Description |
|--------|-------|-------------|
| `--web-socket` | `-W` | Enable WebSocket transport mode |
| `--web-socket-header` | `-H` | Add WebSocket header (can be specified multiple times) |

#### NGROK Options (requires `-DENABLE_NGROK=ON`)

| Option | Description |
|--------|-------------|
| `--ngrok-api-key` | NGROK API key or `ENV:VARIABLE` to read from environment (default: `ENV:NGROK_API_KEY`) |
| `--ngrok-dst-tcp-endpoint` | NGROK endpoint: `id=ID`, `uri=REGEX`, or `list` to list endpoints |
| `--ngrok-keep-alive` | Enable keep-alive for NGROK connection (default: 270s) |

### Server Mode

On the server side (the side that has a public IP address) you can run the
`wg-tcp-tunnel` as follows:

```sh
wg-tcp-tunnel --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820
```

This will tell the `wg-tcp-tunnel` to listen on all interfaces on port 51820
for TCP connections and forward them to the local WireGuard instance. This
repository contains a [systemd](https://systemd.io/) service file that can be
used to run the `wg-tcp-tunnel` as a service. By default, that service will
do exactly the same as the command above.

### Client Mode

On the client side one can run the `wg-tcp-tunnel` as follows:

```sh
wg-tcp-tunnel --src-udp=127.0.0.1:51822 --dst-tcp=<SERVER-IP>:51820
```

This will tell the `wg-tcp-tunnel` to listen on the loopback interface on port
51822 for UDP connections and forward them to the server's public IP address
over TCP. Then in the WireGuard configuration file one needs to specify the
peer's endpoint address as `Endpoint = 127.0.0.1:51822`. Simple as that.

### Routing Mode (Multiple UDP Destinations)

When running multiple WireGuard interfaces on different ports, you can use
routing mode to multiplex them over a single TCP port:

**Server (routing mode with multiple UDP destinations):**

```sh
wg-tcp-tunnel -T 0.0.0.0:443 -u 127.0.0.1:51820 -u 127.0.0.1:51821 -u 127.0.0.1:51822
```

**Client (connecting to a specific route):**

```sh
# Route to port 51821 on the server
wg-tcp-tunnel --src-udp=127.0.0.1:51821 --dst-tcp=<SERVER-IP>:443 --routing-id=51821
```

The client sends a 2-byte big-endian routing ID at connection start, which
the server uses to route traffic to the appropriate UDP destination.

### TLS/SSL Encrypted Tunnel

For secure transport over untrusted networks:

**Server with TLS:**

```sh
wg-tcp-tunnel --tls \
  --tls-cert=/path/to/server.crt \
  --tls-key=/path/to/server.key \
  --src-tcp=0.0.0.0:51820 \
  --dst-udp=127.0.0.1:51820
```

**Client with TLS:**

```sh
# With CA verification
wg-tcp-tunnel --tls \
  --tls-ca=/path/to/ca.crt \
  --src-udp=127.0.0.1:51822 \
  --dst-tcp=<SERVER-IP>:51820

# Allow self-signed certificates
wg-tcp-tunnel --tls \
  --tls-allow-self-signed \
  --src-udp=127.0.0.1:51822 \
  --dst-tcp=<SERVER-IP>:51820
```

### WebSocket Transport

WebSocket transport is useful for traversing HTTP proxies and firewalls:

**Server with WebSocket:**

```sh
wg-tcp-tunnel --web-socket \
  --src-tcp=0.0.0.0:443 \
  --dst-udp=127.0.0.1:51820
```

**Client with WebSocket:**

```sh
wg-tcp-tunnel --web-socket \
  --src-udp=127.0.0.1:51822 \
  --dst-tcp=<SERVER-IP>:443
```

**WebSocket over TLS (WSS):**

```sh
# Server
wg-tcp-tunnel --tls --web-socket \
  --tls-cert=/path/to/server.crt \
  --tls-key=/path/to/server.key \
  --src-tcp=0.0.0.0:443 \
  --dst-udp=127.0.0.1:51820

# Client
wg-tcp-tunnel --tls --web-socket \
  --tls-ca=/path/to/ca.crt \
  --src-udp=127.0.0.1:51822 \
  --dst-tcp=<SERVER-IP>:443
```

**Custom WebSocket headers (e.g., for authentication):**

```sh
wg-tcp-tunnel --web-socket \
  --web-socket-header="Authorization: Bearer <token>" \
  --web-socket-header="X-Custom-Header: value" \
  --src-udp=127.0.0.1:51822 \
  --dst-tcp=<SERVER-IP>:443
```

### NGROK Integration

When configured with `-DENABLE_NGROK=ON`, the `wg-tcp-tunnel` provides
support for getting NGROK endpoints dynamically:

```sh
# List available NGROK endpoints
wg-tcp-tunnel --ngrok-dst-tcp-endpoint=list

# Connect using NGROK endpoint ID
wg-tcp-tunnel --ngrok-api-key=<KEY> \
  --ngrok-dst-tcp-endpoint=id=<ENDPOINT-ID> \
  --src-udp=127.0.0.1:51822

# Connect using NGROK endpoint URI regex
wg-tcp-tunnel --ngrok-api-key=ENV:NGROK_API_KEY \
  --ngrok-dst-tcp-endpoint=uri=tcp:.* \
  --src-udp=127.0.0.1:51822
```

### Running as a Service

**Systemd (Linux):**

The repository contains a systemd service file. After building with
`-DENABLE_SYSTEMD=ON`, the service can be managed with:

```sh
sudo systemctl enable wg-tcp-tunnel
sudo systemctl start wg-tcp-tunnel
```

**Runit (Termux):**

On Termux, the `wg-tcp-tunnel` can be run as a service using the
[termux-services](https://wiki.termux.com/wiki/Termux-services) package. In
order to automatically install the "wg-tcp-tunnel" service, configure the
project with `-DENABLE_RUNIT=ON`. For `wg-tcp-tunnel` command line arguments
customization use the `-DWGTT_RUNIT_ARGS="..."` option.

## Performance Tuning

### Environment Variables

| Variable | Description | Default |
|----------|-------------|---------|
| `WG_TCP_TUNNEL_THREADS` | Number of worker threads | Auto-detect CPU count |
| `WG_TCP_TUNNEL_CPU_AFFINITY` | Pin threads to specific CPUs (Linux only) | Not set |
| `MAX_CONNECTIONS` | Maximum concurrent TCP connections per UDP source | 100 |
| `MAX_QUEUE_SIZE` | Maximum packet queue size for buffering | 1000 |
| `ENABLE_WARMUP` | Enable connection warmup (pre-establish TCP connections) | Disabled |

### Multithreading (Default)

By default, `wg-tcp-tunnel` uses multiple worker threads to fully utilize
multi-core CPUs. The number of threads defaults to the number of CPU cores
detected on the system.

**Thread Configuration:**

- `WG_TCP_TUNNEL_THREADS`: Override the number of worker threads.
  - Set to `1` to force single-threaded mode (backward compatible).
  - Set to a specific number (e.g., `4`) to use that many threads.
  - Default: Auto-detect CPU count.

- `WG_TCP_TUNNEL_CPU_AFFINITY` (Linux only): Pin threads to specific CPU cores.
  - Format: Comma-separated list of CPU numbers (e.g., `0,2,4,6`).
  - When set, threads are pinned to the specified CPUs in round-robin fashion.
  - Useful for NUMA-aware deployments or isolating tunnel traffic to specific cores.

**Examples:**

```bash
# Use 4 threads explicitly
export WG_TCP_TUNNEL_THREADS=4
wg-tcp-tunnel --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820

# Force single-threaded mode (backward compatible)
export WG_TCP_TUNNEL_THREADS=1
wg-tcp-tunnel --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820

# Pin threads to specific CPUs (Linux)
export WG_TCP_TUNNEL_THREADS=4
export WG_TCP_TUNNEL_CPU_AFFINITY=0,2,4,6
wg-tcp-tunnel --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820
```

### Connection Management

**MAX_CONNECTIONS:**

Limits the number of concurrent TCP connections per UDP source address:

```bash
export MAX_CONNECTIONS=200
wg-tcp-tunnel --src-udp=127.0.0.1:51822 --dst-tcp=<SERVER-IP>:51820

# Or use command-line option (takes precedence over environment variable)
wg-tcp-tunnel --max-connections=200 --src-udp=127.0.0.1:51822 --dst-tcp=<SERVER-IP>:51820
```

**MAX_QUEUE_SIZE:**

Controls the packet queue buffer size for handling traffic bursts:

```bash
export MAX_QUEUE_SIZE=2000
wg-tcp-tunnel --src-udp=127.0.0.1:51822 --dst-tcp=<SERVER-IP>:51820
```

### Connection Warmup

Enable connection warmup to pre-establish TCP connections, reducing latency
for the first packets:

```bash
export ENABLE_WARMUP=true
wg-tcp-tunnel --src-udp=127.0.0.1:51822 --dst-tcp=<SERVER-IP>:51820
```

Valid values: `1`, `true`, `yes` (case-insensitive) to enable.

### TCP Keep-Alive

Enable TCP keep-alive to detect and clean up dead connections:

```bash
# Enable with default 120 second idle time
wg-tcp-tunnel --tcp-keep-alive --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820

# Enable with custom 60 second idle time
wg-tcp-tunnel --tcp-keep-alive=60 --src-tcp=0.0.0.0:51820 --dst-udp=127.0.0.1:51820
```

## License

This project is licensed under the MIT license. See the [LICENSE](LICENSE) file
for details.
