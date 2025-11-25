#!/bin/bash

##############################################################################################
# Update Caliper Connection Profile with actual GKE LoadBalancer IPs
##############################################################################################

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CALIPER_DIR="${PROJECT_DIR}/caliper-workspace"

CLUSTER1_CONTEXT="gke_sabbir-thesis_asia-south1-a_cloud1-org1"
CLUSTER2_CONTEXT="gke_sabbir-thesis_asia-south1-b_cloud2-org2"

log() { echo -e "${GREEN}[$(date +'%H:%M:%S')]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }

log "Fetching external IPs from GKE..."

# Get Orderer IP
kubectl config use-context "$CLUSTER1_CONTEXT" >/dev/null 2>&1
ORDERER_IP=$(kubectl get svc orderer1 -n ordererorg-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)

# Get Peer0 Org1 IP
PEER0_ORG1_IP=$(kubectl get svc peer0 -n org1-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)

# Get Peer0 Org2 IP
kubectl config use-context "$CLUSTER2_CONTEXT" >/dev/null 2>&1
PEER0_ORG2_IP=$(kubectl get svc peer0 -n org2-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)

echo ""
echo "External IPs:"
echo "  Orderer:    ${ORDERER_IP:-'Not available'}"
echo "  Peer0 Org1: ${PEER0_ORG1_IP:-'Not available'}"
echo "  Peer0 Org2: ${PEER0_ORG2_IP:-'Not available'}"
echo ""

if [ -z "$ORDERER_IP" ] || [ -z "$PEER0_ORG1_IP" ]; then
    warn "Some IPs are not available. Make sure LoadBalancer services have external IPs."
    warn "Run: kubectl get svc -A | grep LoadBalancer"
    exit 1
fi

log "Updating connection profile..."

sed -i "s/ORDERER_IP/${ORDERER_IP}/g" "${CALIPER_DIR}/networks/connection-profile-org1.yaml"
sed -i "s/PEER0_ORG1_IP/${PEER0_ORG1_IP}/g" "${CALIPER_DIR}/networks/connection-profile-org1.yaml"

# Save IPs to file for reference
cat > "${PROJECT_DIR}/build/external-ips.txt" <<EOF
# GKE External IPs - Generated $(date)
ORDERER_IP=${ORDERER_IP}
PEER0_ORG1_IP=${PEER0_ORG1_IP}
PEER0_ORG2_IP=${PEER0_ORG2_IP}
EOF

log "Caliper connection profile updated!"
log "You can now run: cd caliper-workspace && ./run-benchmark.sh"
