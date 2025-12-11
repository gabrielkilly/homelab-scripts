#!/bin/bash
#
# Proxmox VM/CT Inventory and Documentation Script
# Generates comprehensive documentation of all VMs and containers with resource usage
#

set -e

# Configuration
OUTPUT_DIR="${1:-/tmp/proxmox-inventory}"
TIMESTAMP=$(date +"%Y%m%d_%H%M%S")
NODE=$(hostname)

# Create output directory
mkdir -p "$OUTPUT_DIR"

# Output files
JSON_FILE="$OUTPUT_DIR/proxmox-inventory.json"
MD_FILE="$OUTPUT_DIR/proxmox-inventory.md"
CSV_FILE="$OUTPUT_DIR/proxmox-inventory.csv"

echo "Generating Proxmox inventory documentation..."
echo "Node: $NODE"
echo "Output directory: $OUTPUT_DIR"
echo ""

# Start JSON structure
echo "{" > "$JSON_FILE"
echo "  \"timestamp\": \"$(date -Iseconds)\"," >> "$JSON_FILE"
echo "  \"node\": \"$NODE\"," >> "$JSON_FILE"
echo "  \"vms\": [" >> "$JSON_FILE"

# Start Markdown
cat > "$MD_FILE" << EOF
# Proxmox Infrastructure Inventory

**Generated:** $(date)  
**Node:** $NODE

---

## Summary

EOF

# Initialize counters
vm_count=0
ct_count=0
total_cpu=0
total_ram=0
running_count=0

# Get host total RAM
host_total_ram_kb=$(grep MemTotal /proc/meminfo | awk '{print $2}')
host_total_ram=$((host_total_ram_kb / 1024))  # Convert to MB

# Get host total CPU cores
host_total_cpu=$(nproc)

# Get VM list
echo "Collecting VM information..."
vm_list=$(qm list 2>/dev/null | awk 'NR>1 {print $1}' || echo "")

# Process VMs
first_vm=true
for vmid in $vm_list; do
    if [ "$first_vm" = false ]; then
        echo "," >> "$JSON_FILE"
    fi
    first_vm=false
    
    # Get VM config and status
    config=$(qm config "$vmid" 2>/dev/null || echo "")
    status=$(qm status "$vmid" 2>/dev/null || echo "status: unknown")
    
    # Extract key information
    name=$(echo "$config" | grep "^name:" | cut -d' ' -f2- || echo "VM-$vmid")
    cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
    memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
    vm_status=$(echo "$status" | grep "status:" | awk '{print $2}')
    ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
    
    # Get storage info
    bootdisk=$(echo "$config" | grep "^bootdisk:" | cut -d' ' -f2 || echo "")
    if [ -n "$bootdisk" ]; then
        disk_line=$(echo "$config" | grep "^${bootdisk}:")
        disk_size=$(echo "$disk_line" | grep -oP 'size=\K[^,]+' || echo "unknown")
    else
        # Try to find any disk
        disk_size=$(echo "$config" | grep -E "^(scsi|virtio|ide|sata)[0-9]+:" | head -1 | grep -oP 'size=\K[^,]+' || echo "unknown")
    fi
    
    # Get current resource usage if running
    cpu_usage="N/A"
    mem_usage="N/A"
    if [ "$vm_status" = "running" ]; then
        running_count=$((running_count + 1))
        # Try to get current usage
        current_stats=$(pvesh get /nodes/$NODE/qemu/$vmid/status/current 2>/dev/null || echo "")
        if [ -n "$current_stats" ]; then
            cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
            mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
        fi
    fi
    
    # Update counters
    vm_count=$((vm_count + 1))
    total_cpu=$((total_cpu + cores))
    total_ram=$((total_ram + memory))
    
    # Write to JSON
    cat >> "$JSON_FILE" << EOF
    {
      "type": "vm",
      "vmid": $vmid,
      "name": "$name",
      "status": "$vm_status",
      "ostype": "$ostype",
      "cores": $cores,
      "memory_mb": $memory,
      "disk_size": "$disk_size",
      "cpu_usage": "$cpu_usage",
      "mem_usage": "$mem_usage"
    }
EOF
done

# Get CT list
echo "Collecting container information..."
ct_list=$(pct list 2>/dev/null | awk 'NR>1 {print $1}' || echo "")

# Process Containers
for ctid in $ct_list; do
    if [ "$first_vm" = false ] || [ "$vm_count" -gt 0 ]; then
        echo "," >> "$JSON_FILE"
    fi
    first_vm=false
    
    # Get CT config and status
    config=$(pct config "$ctid" 2>/dev/null || echo "")
    status=$(pct status "$ctid" 2>/dev/null || echo "status: unknown")
    
    # Extract key information
    hostname=$(echo "$config" | grep "^hostname:" | cut -d' ' -f2 || echo "CT-$ctid")
    cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
    memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
    ct_status=$(echo "$status" | grep "status:" | awk '{print $2}')
    ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
    
    # Get storage info
    rootfs=$(echo "$config" | grep "^rootfs:" | cut -d' ' -f2- || echo "")
    disk_size=$(echo "$rootfs" | grep -oP 'size=\K[^,]+' || echo "unknown")
    
    # Get current resource usage if running
    cpu_usage="N/A"
    mem_usage="N/A"
    if [ "$ct_status" = "running" ]; then
        running_count=$((running_count + 1))
        current_stats=$(pvesh get /nodes/$NODE/lxc/$ctid/status/current 2>/dev/null || echo "")
        if [ -n "$current_stats" ]; then
            cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
            mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
        fi
    fi
    
    # Update counters
    ct_count=$((ct_count + 1))
    total_cpu=$((total_cpu + cores))
    total_ram=$((total_ram + memory))
    
    # Write to JSON
    cat >> "$JSON_FILE" << EOF
    {
      "type": "container",
      "vmid": $ctid,
      "name": "$hostname",
      "status": "$ct_status",
      "ostype": "$ostype",
      "cores": $cores,
      "memory_mb": $memory,
      "disk_size": "$disk_size",
      "cpu_usage": "$cpu_usage",
      "mem_usage": "$mem_usage"
    }
EOF
done

# Close JSON
echo "" >> "$JSON_FILE"
echo "  ]" >> "$JSON_FILE"
echo "}" >> "$JSON_FILE"

# Add summary to markdown
# Calculate RAM usage
available_ram=$((host_total_ram - total_ram))
if [ $host_total_ram -gt 0 ]; then
    ram_usage_pct=$(awk "BEGIN {printf \"%.1f\", ($total_ram / $host_total_ram) * 100}")
else
    ram_usage_pct="0.0"
fi

# Create visual bar chart for RAM
bar_width=50
if [ $host_total_ram -gt 0 ]; then
    allocated_bars=$(awk "BEGIN {printf \"%.0f\", ($total_ram / $host_total_ram) * $bar_width}")
    available_bars=$((bar_width - allocated_bars))
else
    allocated_bars=0
    available_bars=$bar_width
fi

# Build the bar
allocated_bar=$(printf '█%.0s' $(seq 1 $allocated_bars))
available_bar=$(printf '░%.0s' $(seq 1 $available_bars))

cat >> "$MD_FILE" << EOF
- **Total VMs:** $vm_count
- **Total Containers:** $ct_count
- **Running:** $running_count
- **Total Allocated CPUs:** $total_cpu cores
- **Total Allocated RAM:** $((total_ram / 1024)) GB

## RAM Usage

- **Host Total RAM:** $((host_total_ram / 1024)) GB ($host_total_ram MB)
- **Allocated RAM:** $((total_ram / 1024)) GB ($total_ram MB)
- **Available RAM:** $((available_ram / 1024)) GB ($available_ram MB)
- **Usage:** ${ram_usage_pct}%

\`\`\`
RAM Usage: [${allocated_bar}${available_bar}] ${ram_usage_pct}%
           └─ Allocated: $((total_ram / 1024)) GB
           └─ Available: $((available_ram / 1024)) GB
\`\`\`

### RAM Distribution

| Category | RAM (GB) | RAM (MB) | Percentage |
|----------|----------|----------|------------|
| Allocated to VMs/CTs | $((total_ram / 1024)) GB | $total_ram MB | ${ram_usage_pct}% |
| Available | $((available_ram / 1024)) GB | $available_ram MB | $(awk "BEGIN {printf \"%.1f\", 100 - $ram_usage_pct}")% |
| **Total** | **$((host_total_ram / 1024)) GB** | **$host_total_ram MB** | **100%** |

## CPU Usage

EOF

# Calculate CPU usage
available_cpu=$((host_total_cpu - total_cpu))
if [ $host_total_cpu -gt 0 ]; then
    cpu_usage_pct=$(awk "BEGIN {printf \"%.1f\", ($total_cpu / $host_total_cpu) * 100}")
else
    cpu_usage_pct="0.0"
fi

# Create visual bar chart for CPU
if [ $host_total_cpu -gt 0 ]; then
    cpu_allocated_bars=$(awk "BEGIN {printf \"%.0f\", ($total_cpu / $host_total_cpu) * $bar_width}")
    cpu_available_bars=$((bar_width - cpu_allocated_bars))
else
    cpu_allocated_bars=0
    cpu_available_bars=$bar_width
fi

# Build the CPU bar
cpu_allocated_bar=$(printf '█%.0s' $(seq 1 $cpu_allocated_bars))
cpu_available_bar=$(printf '░%.0s' $(seq 1 $cpu_available_bars))

cat >> "$MD_FILE" << EOF
- **Host Total CPU Cores:** $host_total_cpu cores
- **Allocated CPU Cores:** $total_cpu cores
- **Available CPU Cores:** $available_cpu cores
- **Usage:** ${cpu_usage_pct}%

\`\`\`
CPU Usage: [${cpu_allocated_bar}${cpu_available_bar}] ${cpu_usage_pct}%
           └─ Allocated: $total_cpu cores
           └─ Available: $available_cpu cores
\`\`\`

### CPU Distribution

| Category | CPU Cores | Percentage |
|----------|-----------|------------|
| Allocated to VMs/CTs | $total_cpu cores | ${cpu_usage_pct}% |
| Available | $available_cpu cores | $(awk "BEGIN {printf \"%.1f\", 100 - $cpu_usage_pct}")% |
| **Total** | **$host_total_cpu cores** | **100%** |

---

## Virtual Machines

EOF

# Write VM details to markdown
if [ -n "$vm_list" ]; then
    for vmid in $vm_list; do
        config=$(qm config "$vmid" 2>/dev/null || echo "")
        status=$(qm status "$vmid" 2>/dev/null || echo "status: unknown")
        
        name=$(echo "$config" | grep "^name:" | cut -d' ' -f2- || echo "VM-$vmid")
        cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
        memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
        vm_status=$(echo "$status" | grep "status:" | awk '{print $2}')
        ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
        
        bootdisk=$(echo "$config" | grep "^bootdisk:" | cut -d' ' -f2 || echo "")
        if [ -n "$bootdisk" ]; then
            disk_line=$(echo "$config" | grep "^${bootdisk}:")
            disk_size=$(echo "$disk_line" | grep -oP 'size=\K[^,]+' || echo "unknown")
        else
            disk_size=$(echo "$config" | grep -E "^(scsi|virtio|ide|sata)[0-9]+:" | head -1 | grep -oP 'size=\K[^,]+' || echo "unknown")
        fi
        
        net=$(echo "$config" | grep "^net0:" | cut -d' ' -f2- || echo "none")
        
        cat >> "$MD_FILE" << EOF
### VM $vmid - $name

- **Status:** $vm_status
- **OS Type:** $ostype
- **CPU Cores:** $cores
- **Memory:** $((memory / 1024)) GB
- **Disk Size:** $disk_size
- **Network:** $net

EOF

        if [ "$vm_status" = "running" ]; then
            current_stats=$(pvesh get /nodes/$NODE/qemu/$vmid/status/current 2>/dev/null || echo "")
            if [ -n "$current_stats" ]; then
                cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
                mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
                if [ "$mem_usage" != "N/A" ] && [ "$memory" -gt 0 ]; then
                    mem_pct=$(awk "BEGIN {printf \"%.1f\", ($mem_usage / ($memory * 1048576)) * 100}")
                    echo "- **Current CPU Usage:** ${cpu_usage} (${cpu_usage}00%)" >> "$MD_FILE"
                    echo "- **Current Memory Usage:** $((mem_usage / 1048576)) MB ($mem_pct%)" >> "$MD_FILE"
                fi
            fi
        fi
        
        echo "" >> "$MD_FILE"
    done
else
    echo "*No VMs found*" >> "$MD_FILE"
    echo "" >> "$MD_FILE"
fi

# Write CT details to markdown
cat >> "$MD_FILE" << EOF

---

## Containers

EOF

if [ -n "$ct_list" ]; then
    for ctid in $ct_list; do
        config=$(pct config "$ctid" 2>/dev/null || echo "")
        status=$(pct status "$ctid" 2>/dev/null || echo "status: unknown")
        
        hostname=$(echo "$config" | grep "^hostname:" | cut -d' ' -f2 || echo "CT-$ctid")
        cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
        memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
        ct_status=$(echo "$status" | grep "status:" | awk '{print $2}')
        ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
        
        rootfs=$(echo "$config" | grep "^rootfs:" | cut -d' ' -f2- || echo "")
        disk_size=$(echo "$rootfs" | grep -oP 'size=\K[^,]+' || echo "unknown")
        
        net=$(echo "$config" | grep "^net0:" | cut -d' ' -f2- || echo "none")
        
        cat >> "$MD_FILE" << EOF
### CT $ctid - $hostname

- **Status:** $ct_status
- **OS Type:** $ostype
- **CPU Cores:** $cores
- **Memory:** $((memory / 1024)) GB
- **Disk Size:** $disk_size
- **Network:** $net

EOF

        if [ "$ct_status" = "running" ]; then
            current_stats=$(pvesh get /nodes/$NODE/lxc/$ctid/status/current 2>/dev/null || echo "")
            if [ -n "$current_stats" ]; then
                cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
                mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
                if [ "$mem_usage" != "N/A" ] && [ "$memory" -gt 0 ]; then
                    mem_pct=$(awk "BEGIN {printf \"%.1f\", ($mem_usage / ($memory * 1048576)) * 100}")
                    echo "- **Current CPU Usage:** ${cpu_usage} (${cpu_usage}00%)" >> "$MD_FILE"
                    echo "- **Current Memory Usage:** $((mem_usage / 1048576)) MB ($mem_pct%)" >> "$MD_FILE"
                fi
            fi
        fi
        
        echo "" >> "$MD_FILE"
    done
else
    echo "*No containers found*" >> "$MD_FILE"
    echo "" >> "$MD_FILE"
fi

# Create CSV file
echo "Type,VMID,Name,Status,OS Type,CPU Cores,Memory (MB),Disk Size,CPU Usage,Memory Usage (MB)" > "$CSV_FILE"

# Add VMs to CSV
if [ -n "$vm_list" ]; then
    for vmid in $vm_list; do
        config=$(qm config "$vmid" 2>/dev/null || echo "")
        status=$(qm status "$vmid" 2>/dev/null || echo "status: unknown")
        
        name=$(echo "$config" | grep "^name:" | cut -d' ' -f2- || echo "VM-$vmid")
        cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
        memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
        vm_status=$(echo "$status" | grep "status:" | awk '{print $2}')
        ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
        
        bootdisk=$(echo "$config" | grep "^bootdisk:" | cut -d' ' -f2 || echo "")
        if [ -n "$bootdisk" ]; then
            disk_line=$(echo "$config" | grep "^${bootdisk}:")
            disk_size=$(echo "$disk_line" | grep -oP 'size=\K[^,]+' || echo "unknown")
        else
            disk_size=$(echo "$config" | grep -E "^(scsi|virtio|ide|sata)[0-9]+:" | head -1 | grep -oP 'size=\K[^,]+' || echo "unknown")
        fi
        
        cpu_usage="N/A"
        mem_usage="N/A"
        if [ "$vm_status" = "running" ]; then
            current_stats=$(pvesh get /nodes/$NODE/qemu/$vmid/status/current 2>/dev/null || echo "")
            if [ -n "$current_stats" ]; then
                cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
                mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
                [ "$mem_usage" != "N/A" ] && mem_usage=$((mem_usage / 1048576))
            fi
        fi
        
        echo "VM,$vmid,\"$name\",$vm_status,$ostype,$cores,$memory,$disk_size,$cpu_usage,$mem_usage" >> "$CSV_FILE"
    done
fi

# Add CTs to CSV
if [ -n "$ct_list" ]; then
    for ctid in $ct_list; do
        config=$(pct config "$ctid" 2>/dev/null || echo "")
        status=$(pct status "$ctid" 2>/dev/null || echo "status: unknown")
        
        hostname=$(echo "$config" | grep "^hostname:" | cut -d' ' -f2 || echo "CT-$ctid")
        cores=$(echo "$config" | grep "^cores:" | cut -d' ' -f2 || echo "1")
        memory=$(echo "$config" | grep "^memory:" | cut -d' ' -f2 || echo "0")
        ct_status=$(echo "$status" | grep "status:" | awk '{print $2}')
        ostype=$(echo "$config" | grep "^ostype:" | cut -d' ' -f2 || echo "unknown")
        
        rootfs=$(echo "$config" | grep "^rootfs:" | cut -d' ' -f2- || echo "")
        disk_size=$(echo "$rootfs" | grep -oP 'size=\K[^,]+' || echo "unknown")
        
        cpu_usage="N/A"
        mem_usage="N/A"
        if [ "$ct_status" = "running" ]; then
            current_stats=$(pvesh get /nodes/$NODE/lxc/$ctid/status/current 2>/dev/null || echo "")
            if [ -n "$current_stats" ]; then
                cpu_usage=$(echo "$current_stats" | grep -oP '"cpu":\s*\K[0-9.]+' || echo "N/A")
                mem_usage=$(echo "$current_stats" | grep -oP '"mem":\s*\K[0-9]+' || echo "N/A")
                [ "$mem_usage" != "N/A" ] && mem_usage=$((mem_usage / 1048576))
            fi
        fi
        
        echo "Container,$ctid,\"$hostname\",$ct_status,$ostype,$cores,$memory,$disk_size,$cpu_usage,$mem_usage" >> "$CSV_FILE"
    done
fi

echo ""
echo "✓ Documentation generated successfully!"
echo ""
echo "Generated files:"
echo "  - JSON: $JSON_FILE"
echo "  - Markdown: $MD_FILE"
echo "  - CSV: $CSV_FILE"
echo ""
echo "Summary:"
echo "  - VMs: $vm_count"
echo "  - Containers: $ct_count"
echo "  - Running: $running_count"
echo "  - Total allocated CPUs: $total_cpu cores"
echo "  - Total allocated RAM: $((total_ram / 1024)) GB"

