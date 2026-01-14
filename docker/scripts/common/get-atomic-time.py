#!/usr/bin/env python3
"""
Get atomic monotonic time for precise measurements.
Uses time.monotonic() which is not affected by system clock adjustments.
"""
import time

# Use monotonic time for atomic, precise measurements
# This is not affected by system clock adjustments (NTP, manual changes, etc.)
monotonic_time = time.monotonic()
print(f"{monotonic_time:.9f}")
