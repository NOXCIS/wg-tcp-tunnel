#!/usr/bin/env python3
"""
Bandwidth test using speedtest-cli
Usage: bandwidth-test-speedtest.py [duration]
Tests download and upload speeds through the WireGuard tunnel
"""

import sys
import os
import subprocess
import json
import time
import shutil
import re

def output_zero_results():
    """Output zero results and exit"""
    print("BANDWIDTH_TEST_RESULTS")
    print("UPLOAD_MBPS=0.00")
    print("DOWNLOAD_MBPS=0.00")
    print("UPLOAD_KBPS=0.00")
    print("DOWNLOAD_KBPS=0.00")
    print("STATUS=Failed")
    sys.exit(0)

def parse_speedtest_output(output):
    """Parse speedtest-cli output to extract speeds"""
    upload_mbps = 0.0
    download_mbps = 0.0
    
    # Try to extract from JSON output first
    try:
        # Look for JSON in output
        json_match = re.search(r'\{.*\}', output, re.DOTALL)
        if json_match:
            data = json.loads(json_match.group())
            # speedtest-cli JSON format
            if 'download' in data:
                download_mbps = data['download'] / 1_000_000  # Convert from bits to Mbps
            if 'upload' in data:
                upload_mbps = data['upload'] / 1_000_000
    except (json.JSONDecodeError, KeyError):
        pass
    
    # Fallback: parse text output
    # Download speed
    download_match = re.search(r'Download:\s*([\d.]+)\s*([KMGT]?bit/s|Mbit/s|Mbps)', output, re.IGNORECASE)
    if download_match:
        speed = float(download_match.group(1))
        unit = download_match.group(2).upper()
        if 'K' in unit:
            download_mbps = speed / 1000
        elif 'M' in unit:
            download_mbps = speed
        elif 'G' in unit:
            download_mbps = speed * 1000
        else:
            download_mbps = speed / 1_000_000  # Assume bits
    
    # Upload speed
    upload_match = re.search(r'Upload:\s*([\d.]+)\s*([KMGT]?bit/s|Mbit/s|Mbps)', output, re.IGNORECASE)
    if upload_match:
        speed = float(upload_match.group(1))
        unit = upload_match.group(2).upper()
        if 'K' in unit:
            upload_mbps = speed / 1000
        elif 'M' in unit:
            upload_mbps = speed
        elif 'G' in unit:
            upload_mbps = speed * 1000
        else:
            upload_mbps = speed / 1_000_000  # Assume bits
    
    return download_mbps, upload_mbps

def main():
    # Parse arguments
    duration = int(sys.argv[1]) if len(sys.argv) > 1 else 10
    
    # Verify speedtest-cli command is available
    speedtest_cmd = shutil.which("speedtest-cli") or shutil.which("speedtest")
    if not speedtest_cmd:
        print("ERROR: speedtest-cli command not found")
        print("Install with: pip3 install speedtest-cli")
        output_zero_results()
    
    print(f"Starting bandwidth test using speedtest-cli")
    print(f"Duration: {duration} seconds (approximate)")
    print("Note: speedtest-cli will test actual internet connectivity through the tunnel")
    
    upload_mbps = 0.0
    download_mbps = 0.0
    upload_kbps = 0.0
    download_kbps = 0.0
    status = "Success"
    
    try:
        print(f"\nRunning speedtest...")
        # Run speedtest-cli with JSON output for easier parsing
        # Use --simple for simpler output, or --json for JSON
        result = subprocess.run(
            [speedtest_cmd, "--json", "--secure"],
            capture_output=True,
            text=True,
            timeout=duration + 30  # Give extra time for speedtest
        )
        
        if result.returncode == 0:
            try:
                data = json.loads(result.stdout)
                # speedtest-cli JSON format
                download_bps = data.get("download", 0)
                upload_bps = data.get("upload", 0)
                
                if download_bps > 0:
                    download_mbps = download_bps / 1_000_000  # Convert from bits to Mbps
                    download_kbps = download_bps / 1_000  # Convert to Kbps
                    print(f"Download: {download_mbps:.2f} Mbps ({download_kbps:.2f} Kbps)")
                else:
                    print("Warning: Could not extract download speed from speedtest output")
                
                if upload_bps > 0:
                    upload_mbps = upload_bps / 1_000_000  # Convert from bits to Mbps
                    upload_kbps = upload_bps / 1_000  # Convert to Kbps
                    print(f"Upload: {upload_mbps:.2f} Mbps ({upload_kbps:.2f} Kbps)")
                else:
                    print("Warning: Could not extract upload speed from speedtest output")
                    
            except json.JSONDecodeError as e:
                print(f"Failed to parse speedtest JSON output: {e}")
                print("Trying to parse text output...")
                # Fallback to text parsing
                download_mbps, upload_mbps = parse_speedtest_output(result.stdout + result.stderr)
                if download_mbps > 0:
                    download_kbps = download_mbps * 1000
                if upload_mbps > 0:
                    upload_kbps = upload_mbps * 1000
        else:
            print(f"speedtest-cli failed with exit code {result.returncode}")
            if result.stderr:
                print(f"Error: {result.stderr}")
            # Try to parse any output we got
            download_mbps, upload_mbps = parse_speedtest_output(result.stdout + result.stderr)
            if download_mbps > 0:
                download_kbps = download_mbps * 1000
            if upload_mbps > 0:
                upload_kbps = upload_mbps * 1000
            if download_mbps == 0 and upload_mbps == 0:
                status = "Failed"
            else:
                status = "Partial"
                
    except subprocess.TimeoutExpired:
        print("Speedtest timed out")
        status = "Failed"
    except Exception as e:
        print(f"Speedtest error: {e}")
        import traceback
        traceback.print_exc()
        status = "Failed"
    
    # Determine overall status
    if upload_mbps == 0 and download_mbps == 0:
        status = "Failed"
    elif upload_mbps == 0 or download_mbps == 0:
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
    print("\nNote: These results reflect actual internet connectivity through the WireGuard tunnel")

if __name__ == "__main__":
    main()
