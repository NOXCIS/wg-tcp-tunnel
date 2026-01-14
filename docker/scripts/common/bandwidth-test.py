#!/usr/bin/env python3
"""
Bandwidth test using iperf3
Usage: bandwidth-test.py <server_ip> [duration] [direction]
direction: 'upload' (default) or 'download'
"""

import sys
import os
import subprocess
import json
import time
import shutil

def output_zero_results():
    """Output zero results and exit"""
    print("BANDWIDTH_TEST_RESULTS")
    print("UPLOAD_MBPS=0.00")
    print("DOWNLOAD_MBPS=0.00")
    print("UPLOAD_KBPS=0.00")
    print("DOWNLOAD_KBPS=0.00")
    print("STATUS=Failed")
    sys.exit(0)

def main():
    # Parse arguments
    if len(sys.argv) < 2:
        print(f"Usage: {sys.argv[0]} <server_ip> [duration] [direction]")
        print("  direction: 'upload' (default), 'download', or 'both'")
        output_zero_results()
    
    server_ip = sys.argv[1]
    duration = int(sys.argv[2]) if len(sys.argv) > 2 else 10
    direction = sys.argv[3].lower() if len(sys.argv) > 3 else "both"
    
    # Verify iperf3 command is available
    if not shutil.which("iperf3"):
        print("ERROR: iperf3 command not found")
        output_zero_results()
    
    print(f"Starting bandwidth test to {server_ip}")
    print(f"Duration: {duration} seconds")
    print(f"Direction: {direction}")
    
    upload_mbps = 0.0
    download_mbps = 0.0
    upload_kbps = 0.0
    download_kbps = 0.0
    status = "Success"
    
    try:
        # Test upload (client -> server)
        if direction in ["upload", "both"]:
            print(f"\nTesting upload bandwidth...")
            try:
                result = subprocess.run(
                    ["iperf3", "-c", server_ip, "-t", str(duration), "-J"],
                    capture_output=True,
                    text=True,
                    timeout=duration + 5
                )
                
                if result.returncode == 0:
                    data = json.loads(result.stdout)
                    # Extract bits per second
                    bps = data.get("end", {}).get("sum_sent", {}).get("bits_per_second", 0)
                    if bps > 0:
                        upload_mbps = bps / 1_000_000  # Convert to Mbps
                        upload_kbps = bps / 1_000  # Convert to Kbps
                        print(f"Upload: {upload_mbps:.2f} Mbps ({upload_kbps:.2f} Kbps)")
                    else:
                        print("Warning: Could not extract upload bandwidth from iperf3 output")
                else:
                    print(f"iperf3 upload test failed with exit code {result.returncode}")
                    if result.stderr:
                        print(f"Error: {result.stderr}")
            except subprocess.TimeoutExpired:
                print("Upload test timed out")
                status = "Partial"
            except json.JSONDecodeError as e:
                print(f"Failed to parse iperf3 JSON output: {e}")
                if result.stdout:
                    print(f"Output: {result.stdout[:200]}")
            except Exception as e:
                print(f"Upload test error: {e}")
                status = "Partial"
        
        # Test download (server -> client)
        if direction in ["download", "both"]:
            print(f"\nTesting download bandwidth...")
            try:
                result = subprocess.run(
                    ["iperf3", "-c", server_ip, "-t", str(duration), "-R", "-J"],
                    capture_output=True,
                    text=True,
                    timeout=duration + 5
                )
                
                if result.returncode == 0:
                    data = json.loads(result.stdout)
                    # Extract bits per second
                    bps = data.get("end", {}).get("sum_received", {}).get("bits_per_second", 0)
                    if bps > 0:
                        download_mbps = bps / 1_000_000  # Convert to Mbps
                        download_kbps = bps / 1_000  # Convert to Kbps
                        print(f"Download: {download_mbps:.2f} Mbps ({download_kbps:.2f} Kbps)")
                    else:
                        print("Warning: Could not extract download bandwidth from iperf3 output")
                else:
                    print(f"iperf3 download test failed with exit code {result.returncode}")
                    if result.stderr:
                        print(f"Error: {result.stderr}")
            except subprocess.TimeoutExpired:
                print("Download test timed out")
                status = "Partial"
            except json.JSONDecodeError as e:
                print(f"Failed to parse iperf3 JSON output: {e}")
                if result.stdout:
                    print(f"Output: {result.stdout[:200]}")
            except Exception as e:
                print(f"Download test error: {e}")
                status = "Partial"
        
        # Determine overall status
        if upload_mbps == 0 and download_mbps == 0:
            status = "Failed"
        elif direction == "both" and (upload_mbps == 0 or download_mbps == 0):
            status = "Partial"
        
        # Output results in parseable format
        print("\n" + "="*50)
        print("BANDWIDTH_TEST_RESULTS")
        print(f"UPLOAD_MBPS={upload_mbps:.2f}")
        print(f"DOWNLOAD_MBPS={download_mbps:.2f}")
        print(f"UPLOAD_KBPS={upload_kbps:.2f}")
        print(f"DOWNLOAD_KBPS={download_kbps:.2f}")
        print(f"STATUS={status}")
        
        # Also output human-readable summary
        print("\n=== Bandwidth Test Results ===")
        print(f"Upload: {upload_mbps:.2f} Mbps ({upload_kbps:.2f} Kbps)")
        print(f"Download: {download_mbps:.2f} Mbps ({download_kbps:.2f} Kbps)")
        print(f"Status: {status}")
        
    except KeyboardInterrupt:
        print("\nTest interrupted by user")
        output_zero_results()
    except Exception as e:
        print(f"ERROR: {e}")
        output_zero_results()

if __name__ == "__main__":
    main()
