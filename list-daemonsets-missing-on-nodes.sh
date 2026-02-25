#!/bin/bash

# --- Configuration ---

# Check for jq installation early, as it's used for getting DaemonSet info
if ! command -v jq &> /dev/null
then
    echo "Error: 'jq' is not installed."
    exit 1
fi

# Dynamically get all node names into a bash array
# This ensures the script runs with Bash, as process substitution and array assignment are Bash features.
IFS=$'\n' TARGET_NODES=($(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{"\n"}{end}'))

if [ ${#TARGET_NODES[@]} -eq 0 ]; then
    echo "Error: No nodes found or TARGET_NODES array is empty. Please check your kubectl configuration and cluster status."
    exit 1
fi

# Create a comma-separated string for display purposes from the TARGET_NODES array
printf -v NODES_DISPLAY_STRING '%s,' "${TARGET_NODES[@]}"
NODES_DISPLAY_STRING="${NODES_DISPLAY_STRING%,}" # Remove the last comma

# Define the specific DaemonSets you want to check.
# Format each entry as "namespace/daemonset_name"
# Example: TARGET_DAEMONSETS=("kube-system/kube-proxy" "my-app/my-daemonset-agent")
# You MUST customize this array with your desired DaemonSets.

TARGET_DAEMONSETS=( "prometheus-operator/prometheus-prometheus-node-exporter") # <-- CUSTOMIZE THIS LINE FOR THE DAEMONSETS YOU ARE LOOKING

if [ ${#TARGET_DAEMONSETS[@]} -eq 0 ]; then
    echo "Error: TARGET_DAEMONSETS array is empty. Please specify the DaemonSets to check in the script."
    exit 1
fi

echo "Checking for DaemonSet pods missing on nodes: $NODES_DISPLAY_STRING"
echo "Only checking the following DaemonSets: ${TARGET_DAEMONSETS[*]}"
echo "----------------------------------------------------"

MISSING_FOUND=false

for DS_FULL_NAME in "${TARGET_DAEMONSETS[@]}"; do
    # Split "namespace/daemonset_name" into separate variables
    if ! [[ "$DS_FULL_NAME" =~ ^[^/]+/[^/]+$ ]]; then
        echo "Warning: Invalid DaemonSet format '$DS_FULL_NAME'. Expected 'namespace/daemonset_name'. Skipping."
        continue
    fi
    DS_NAMESPACE=$(echo "$DS_FULL_NAME" | cut -d'/' -f1)
    DS_NAME=$(echo "$DS_FULL_NAME" | cut -d'/' -f2)

    # Verify the DaemonSet actually exists before proceeding
    if ! kubectl get ds "$DS_NAME" -n "$DS_NAMESPACE" &> /dev/null; then
        echo "Warning: DaemonSet '$DS_FULL_NAME' not found in the cluster. Skipping."
        continue
    fi

    for NODE in "${TARGET_NODES[@]}"; do
        # Check if a pod for this DaemonSet exists on this specific node
        # We look for pods owned by the DaemonSet on the target node,
        # with a 'Running' or 'Pending' phase.
        POD_COUNT=$(kubectl get pods -n "$DS_NAMESPACE" -o json --field-selector spec.nodeName="$NODE" 2>/dev/null | \
                    jq -r --arg ds_name "$DS_NAME" \
                    '.items[] | select(.metadata.ownerReferences[]?.kind == "DaemonSet" and .metadata.ownerReferences[]?.name == $ds_name and (.status.phase == "Running" or .status.phase == "Pending")) | .metadata.name' | wc -l)

        if [ "$POD_COUNT" -eq 0 ]; then
            MISSING_FOUND=true
            echo "MISSING: DaemonSet '$DS_NAME' in namespace '$DS_NAMESPACE' has no running/pending pod on node '$NODE'."
        fi
    done
done

if [ "$MISSING_FOUND" = false ]; then
    echo "----------------------------------------------------"
    echo "No DaemonSet pods were found missing on the specified nodes for the specified DaemonSets."
fi
