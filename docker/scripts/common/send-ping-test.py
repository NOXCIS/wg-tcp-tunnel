#!/usr/bin/env python3
"""
Send ping test: ping google.com for 60 seconds
Usage: send-ping-test.py [duration]
"""

import sys
import os
import subprocess
import signal
import time
import re
import tempfile
import shutil
from pathlib import Path

def output_zero_results():
    """Output zero results and exit"""
    print("PING_TEST_RESULTS")
    print("TRANSMITTED=0")
    print("RECEIVED=0")
    print("PACKET_LOSS=100.00")
    print("SUCCESS_RATE=0.00")
    print("MIN_RTT=N/A")
    print("AVG_RTT=N/A")
    print("MAX_RTT=N/A")
    sys.exit(0)

def main():
    # Parse arguments
    duration = float(sys.argv[1]) if len(sys.argv) > 1 else 60.0
    ping_target = "google.com"
    
    # Verify ping command is available
    if not shutil.which("ping"):
        print("ERROR: ping command not found")
        output_zero_results()
    
    # Use standard ping interval (1 second)
    ping_interval = 1.0
    
    print(f"Starting ping test to {ping_target}")
    print(f"Duration: {duration} seconds")
    print(f"Ping interval: {ping_interval} seconds")
    
    # Create temporary directory for ping outputs
    temp_dir = tempfile.mkdtemp()
    try:
        ping_processes = []
        ping_output_files = []
        
        # Single ping process to google.com
        output_file = os.path.join(temp_dir, "ping_1.txt")
        with open(output_file, 'w') as f:
            pass
        
        # Build ping command - simple ping to google.com
        ping_cmd = ["ping", "-q", "-i", str(ping_interval), "-W", "1", "-c", "1000000", ping_target]
        
        proc = subprocess.Popen(
            ping_cmd,
            stdout=open(output_file, 'w'),
            stderr=subprocess.STDOUT
        )
        ping_processes.append(proc)
        ping_output_files.append(output_file)
        
        print(f"Started ping process to {ping_target}")
        
        # Wait for the specified duration
        time.sleep(duration)
        
        # Send SIGINT to all ping processes to get statistics
        for proc in ping_processes:
            try:
                proc.send_signal(signal.SIGINT)
            except ProcessLookupError:
                pass  # Process already terminated
        
        # Wait for all ping processes to finish
        ping_exit = 0
        for proc in ping_processes:
            try:
                exit_code = proc.wait()
                if exit_code != 0 and exit_code != 130:  # 130 = SIGINT
                    ping_exit = exit_code
            except Exception:
                pass
        
        if ping_exit == 0 or ping_exit == 130:
            print("Ping test completed")
        else:
            print(f"Ping command exited with code: {ping_exit} (continuing to parse results)")
            # Check if we got any output to parse
            if not any(os.path.getsize(f) > 0 for f in ping_output_files if os.path.exists(f)):
                print("No ping output received")
                # Try a simple ping test to verify connectivity
                print("Testing basic connectivity...")
                test_output = os.path.join(temp_dir, "connectivity_test.txt")
                try:
                    subprocess.run(
                        ["ping", "-c", "3", "-W", "1", ping_target],
                        stdout=open(test_output, 'w'),
                        stderr=subprocess.STDOUT,
                        timeout=5
                    )
                except Exception:
                    pass
        
        # Parse ping statistics
        total_transmitted = 0
        total_received = 0
        min_rtt_values = []
        avg_rtt_values = []
        max_rtt_values = []
        
        # Regex patterns for parsing
        stats_pattern = re.compile(r'(\d+)\s+packets?\s+transmitted.*?(\d+)\s+received')
        packet_loss_pattern = re.compile(r'(\d+(?:\.\d+)?)%\s+packet\s+loss')
        rtt_pattern = re.compile(r'rtt\s+min/avg/max[^=]*=\s+([\d.]+)/([\d.]+)/([\d.]+)')
        
        for output_file in ping_output_files:
            if not os.path.exists(output_file) or os.path.getsize(output_file) == 0:
                continue
            
            with open(output_file, 'r') as f:
                content = f.read()
            
            # Extract transmitted and received
            stats_match = stats_pattern.search(content)
            if stats_match:
                tx = int(stats_match.group(1))
                rx = int(stats_match.group(2))
                total_transmitted += tx
                total_received += rx
            
            # Extract RTT statistics
            rtt_match = rtt_pattern.search(content)
            if rtt_match:
                min_rtt = float(rtt_match.group(1))
                avg_rtt = float(rtt_match.group(2))
                max_rtt = float(rtt_match.group(3))
                min_rtt_values.append(min_rtt)
                avg_rtt_values.append(avg_rtt)
                max_rtt_values.append(max_rtt)
        
        # Calculate results
        transmitted = total_transmitted
        received = total_received
        
        if total_transmitted > 0:
            packet_loss = ((total_transmitted - total_received) * 100.0) / total_transmitted
            success_rate = (total_received * 100.0) / total_transmitted
        else:
            packet_loss = 100.0
            success_rate = 0.0
        
        # Aggregate RTT statistics
        if min_rtt_values:
            min_rtt = f"{min(min_rtt_values):.3f}"
        else:
            min_rtt = "N/A"
        
        if avg_rtt_values:
            avg_rtt = f"{sum(avg_rtt_values) / len(avg_rtt_values):.3f}"
        else:
            avg_rtt = "N/A"
        
        if max_rtt_values:
            max_rtt = f"{max(max_rtt_values):.3f}"
        else:
            max_rtt = "N/A"
        
        # Output results in parseable format
        print("PING_TEST_RESULTS")
        print(f"TRANSMITTED={transmitted}")
        print(f"RECEIVED={received}")
        print(f"PACKET_LOSS={packet_loss:.2f}")
        print(f"SUCCESS_RATE={success_rate:.2f}")
        print(f"MIN_RTT={min_rtt}")
        print(f"AVG_RTT={avg_rtt}")
        print(f"MAX_RTT={max_rtt}")
        
        # Also output human-readable summary
        print("")
        print("=== Ping Test Results ===")
        print(f"Packets transmitted: {transmitted}")
        print(f"Packets received: {received}")
        print(f"Packet loss: {packet_loss:.2f}%")
        print(f"Success rate: {success_rate:.2f}%")
        print(f"RTT min/avg/max: {min_rtt}/{avg_rtt}/{max_rtt} ms")
        
    except KeyboardInterrupt:
        # Clean up processes on interrupt
        for proc in ping_processes:
            try:
                proc.terminate()
                proc.wait(timeout=1)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
        output_zero_results()
    except Exception as e:
        print(f"ERROR: {e}")
        output_zero_results()
    finally:
        # Clean up temporary files
        try:
            shutil.rmtree(temp_dir)
        except Exception:
            pass

if __name__ == "__main__":
    main()
