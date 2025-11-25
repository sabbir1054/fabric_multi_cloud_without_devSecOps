#!/bin/bash

##############################################################################################
# Hyperledger Fabric Multi-Cloud GKE Deployment Script
# Uses Bevel Helm Charts directly without GitOps/Ansible
#
# Architecture:
#   Cluster 1 (asia-south1-a): Orderer Org + Org1
#   Cluster 2 (asia-south1-b): Org2
##############################################################################################

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHARTS_DIR="${PROJECT_DIR}/configs/bevel/platforms/hyperledger-fabric/charts"
BUILD_DIR="${PROJECT_DIR}/build"
CRYPTO_DIR="${BUILD_DIR}/crypto-config"

# GKE Configuration
CLUSTER1_CONTEXT="gke_sabbir-thesis_asia-south1-a_cloud1-org1"
CLUSTER2_CONTEXT="gke_sabbir-thesis_asia-south1-b_cloud2-org2"

# Fabric Configuration
FABRIC_VERSION="2.5.4"
FABRIC_CA_VERSION="1.5.7"
CHANNEL_NAME="sensorchannel"
CHAINCODE_NAME="sensor_cc"

# Organization names
ORDERER_ORG="ordererorg"
ORG1="org1"
ORG2="org2"

log() { echo -e "${GREEN}[$(date +'%H:%M:%S')]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }
info() { echo -e "${BLUE}[INFO]${NC} $1"; }
phase() { echo -e "\n${CYAN}══════════════════════════════════════════════════════════════${NC}"; echo -e "${CYAN}  $1${NC}"; echo -e "${CYAN}══════════════════════════════════════════════════════════════${NC}\n"; }

print_banner() {
    echo -e "${CYAN}"
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║   Hyperledger Fabric Multi-Cloud Deployment (Helm-based)     ║"
    echo "║                                                              ║"
    echo "║   Cluster 1: Orderer + Org1 (asia-south1-a)                  ║"
    echo "║   Cluster 2: Org2 (asia-south1-b)                            ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

check_prerequisites() {
    phase "Phase 0: Checking Prerequisites"

    command -v kubectl >/dev/null 2>&1 || error "kubectl is required"
    command -v helm >/dev/null 2>&1 || error "helm is required"
    command -v gcloud >/dev/null 2>&1 || error "gcloud CLI is required"

    # Check cluster connectivity
    log "Checking cluster connectivity..."
    kubectl config use-context "$CLUSTER1_CONTEXT" >/dev/null 2>&1 || error "Cannot connect to Cluster 1"
    kubectl cluster-info >/dev/null 2>&1 || error "Cluster 1 not accessible"

    kubectl config use-context "$CLUSTER2_CONTEXT" >/dev/null 2>&1 || error "Cannot connect to Cluster 2"
    kubectl cluster-info >/dev/null 2>&1 || error "Cluster 2 not accessible"

    log "Prerequisites OK"
}

create_namespaces() {
    phase "Phase 1: Creating Namespaces"

    # Cluster 1: ordererorg-net and org1-net
    kubectl config use-context "$CLUSTER1_CONTEXT"
    log "Creating namespaces on Cluster 1..."
    kubectl create namespace ${ORDERER_ORG}-net --dry-run=client -o yaml | kubectl apply -f -
    kubectl create namespace ${ORG1}-net --dry-run=client -o yaml | kubectl apply -f -

    # Create RBAC for default service account to read secrets
    log "Creating RBAC roles on Cluster 1..."
    for NS in ${ORDERER_ORG}-net ${ORG1}-net; do
        kubectl apply -f - <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: secret-reader
  namespace: ${NS}
rules:
- apiGroups: [""]
  resources: ["secrets"]
  verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: default-secret-reader
  namespace: ${NS}
subjects:
- kind: ServiceAccount
  name: default
  namespace: ${NS}
roleRef:
  kind: Role
  name: secret-reader
  apiGroup: rbac.authorization.k8s.io
EOF
    done

    # Cluster 2: org2-net
    kubectl config use-context "$CLUSTER2_CONTEXT"
    log "Creating namespaces on Cluster 2..."
    kubectl create namespace ${ORG2}-net --dry-run=client -o yaml | kubectl apply -f -

    # Create RBAC for default service account
    log "Creating RBAC roles on Cluster 2..."
    kubectl apply -f - <<EOF
apiVersion: rbac.authorization.k8s.io/v1
kind: Role
metadata:
  name: secret-reader
  namespace: ${ORG2}-net
rules:
- apiGroups: [""]
  resources: ["secrets"]
  verbs: ["get", "list", "watch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: RoleBinding
metadata:
  name: default-secret-reader
  namespace: ${ORG2}-net
subjects:
- kind: ServiceAccount
  name: default
  namespace: ${ORG2}-net
roleRef:
  kind: Role
  name: secret-reader
  apiGroup: rbac.authorization.k8s.io
EOF

    log "Namespaces and RBAC created"
}

generate_crypto_materials() {
    phase "Phase 2: Generating Crypto Materials"

    mkdir -p "${CRYPTO_DIR}"
    mkdir -p "${BUILD_DIR}/channel-artifacts"

    # Create crypto-config.yaml
    cat > "${BUILD_DIR}/crypto-config.yaml" <<EOF
OrdererOrgs:
  - Name: ${ORDERER_ORG}
    Domain: ${ORDERER_ORG}-net
    EnableNodeOUs: true
    Specs:
      - Hostname: orderer1
        SANS:
          - localhost
          - orderer1.${ORDERER_ORG}-net

PeerOrgs:
  - Name: ${ORG1}
    Domain: ${ORG1}-net
    EnableNodeOUs: true
    Template:
      Count: 1
      SANS:
        - localhost
        - peer0.${ORG1}-net
    Users:
      Count: 1

  - Name: ${ORG2}
    Domain: ${ORG2}-net
    EnableNodeOUs: true
    Template:
      Count: 1
      SANS:
        - localhost
        - peer0.${ORG2}-net
    Users:
      Count: 1
EOF

    # Create configtx.yaml - Use /build paths for Docker container
    cat > "${BUILD_DIR}/configtx.yaml" <<EOF
Organizations:
  - &${ORDERER_ORG}
    Name: ${ORDERER_ORG}MSP
    ID: ${ORDERER_ORG}MSP
    MSPDir: /build/crypto-config/ordererOrganizations/${ORDERER_ORG}-net/msp
    Policies:
      Readers:
        Type: Signature
        Rule: "OR('${ORDERER_ORG}MSP.member')"
      Writers:
        Type: Signature
        Rule: "OR('${ORDERER_ORG}MSP.member')"
      Admins:
        Type: Signature
        Rule: "OR('${ORDERER_ORG}MSP.admin')"
    OrdererEndpoints:
      - orderer1.${ORDERER_ORG}-net:7050

  - &${ORG1}
    Name: ${ORG1}MSP
    ID: ${ORG1}MSP
    MSPDir: /build/crypto-config/peerOrganizations/${ORG1}-net/msp
    Policies:
      Readers:
        Type: Signature
        Rule: "OR('${ORG1}MSP.admin', '${ORG1}MSP.peer', '${ORG1}MSP.client')"
      Writers:
        Type: Signature
        Rule: "OR('${ORG1}MSP.admin', '${ORG1}MSP.client')"
      Admins:
        Type: Signature
        Rule: "OR('${ORG1}MSP.admin')"
      Endorsement:
        Type: Signature
        Rule: "OR('${ORG1}MSP.peer')"
    AnchorPeers:
      - Host: peer0.${ORG1}-net
        Port: 7051

  - &${ORG2}
    Name: ${ORG2}MSP
    ID: ${ORG2}MSP
    MSPDir: /build/crypto-config/peerOrganizations/${ORG2}-net/msp
    Policies:
      Readers:
        Type: Signature
        Rule: "OR('${ORG2}MSP.admin', '${ORG2}MSP.peer', '${ORG2}MSP.client')"
      Writers:
        Type: Signature
        Rule: "OR('${ORG2}MSP.admin', '${ORG2}MSP.client')"
      Admins:
        Type: Signature
        Rule: "OR('${ORG2}MSP.admin')"
      Endorsement:
        Type: Signature
        Rule: "OR('${ORG2}MSP.peer')"
    AnchorPeers:
      - Host: peer0.${ORG2}-net
        Port: 7051

Capabilities:
  Channel: &ChannelCapabilities
    V2_0: true
  Orderer: &OrdererCapabilities
    V2_0: true
  Application: &ApplicationCapabilities
    V2_5: true

Application: &ApplicationDefaults
  Organizations:
  Policies:
    Readers:
      Type: ImplicitMeta
      Rule: "ANY Readers"
    Writers:
      Type: ImplicitMeta
      Rule: "ANY Writers"
    Admins:
      Type: ImplicitMeta
      Rule: "MAJORITY Admins"
    LifecycleEndorsement:
      Type: ImplicitMeta
      Rule: "MAJORITY Endorsement"
    Endorsement:
      Type: ImplicitMeta
      Rule: "MAJORITY Endorsement"
  Capabilities:
    <<: *ApplicationCapabilities

Orderer: &OrdererDefaults
  OrdererType: etcdraft
  Addresses:
    - orderer1.${ORDERER_ORG}-net:7050
  BatchTimeout: 2s
  BatchSize:
    MaxMessageCount: 10
    AbsoluteMaxBytes: 99 MB
    PreferredMaxBytes: 512 KB
  EtcdRaft:
    Consenters:
      - Host: orderer1.${ORDERER_ORG}-net
        Port: 7050
        ClientTLSCert: /build/crypto-config/ordererOrganizations/${ORDERER_ORG}-net/orderers/orderer1.${ORDERER_ORG}-net/tls/server.crt
        ServerTLSCert: /build/crypto-config/ordererOrganizations/${ORDERER_ORG}-net/orderers/orderer1.${ORDERER_ORG}-net/tls/server.crt
  Organizations:
  Policies:
    Readers:
      Type: ImplicitMeta
      Rule: "ANY Readers"
    Writers:
      Type: ImplicitMeta
      Rule: "ANY Writers"
    Admins:
      Type: ImplicitMeta
      Rule: "MAJORITY Admins"
    BlockValidation:
      Type: ImplicitMeta
      Rule: "ANY Writers"

Channel: &ChannelDefaults
  Policies:
    Readers:
      Type: ImplicitMeta
      Rule: "ANY Readers"
    Writers:
      Type: ImplicitMeta
      Rule: "ANY Writers"
    Admins:
      Type: ImplicitMeta
      Rule: "MAJORITY Admins"
  Capabilities:
    <<: *ChannelCapabilities

Profiles:
  # Fabric 2.5 application channel profile (no system channel)
  ${CHANNEL_NAME}:
    <<: *ChannelDefaults
    Orderer:
      <<: *OrdererDefaults
      Organizations:
        - *${ORDERER_ORG}
      Capabilities:
        <<: *OrdererCapabilities
    Application:
      <<: *ApplicationDefaults
      Organizations:
        - *${ORG1}
        - *${ORG2}
      Capabilities:
        <<: *ApplicationCapabilities
EOF

    log "Generating crypto materials using cryptogen..."
    docker run --rm \
        -v "${BUILD_DIR}:/build" \
        -w /build \
        --user $(id -u):$(id -g) \
        hyperledger/fabric-tools:${FABRIC_VERSION} \
        cryptogen generate --config=/build/crypto-config.yaml --output=/build/crypto-config

    # For Fabric 2.5 without system channel, we generate application channel genesis block directly
    log "Generating application channel genesis block for Fabric 2.5..."
    docker run --rm \
        -v "${BUILD_DIR}:/build" \
        -e FABRIC_CFG_PATH=/build \
        -w /build \
        --user $(id -u):$(id -g) \
        hyperledger/fabric-tools:${FABRIC_VERSION} \
        configtxgen -profile ${CHANNEL_NAME} -outputBlock /build/channel-artifacts/${CHANNEL_NAME}_genesis.block -channelID ${CHANNEL_NAME}

    log "Crypto materials generated"
}

create_k8s_secrets() {
    phase "Phase 3: Creating Kubernetes Secrets"

    # Helper function to find the private key file (filename varies)
    find_sk() {
        find "$1" -name "*_sk" -o -name "priv_sk" 2>/dev/null | head -1
    }

    # ===== Cluster 1: Orderer Org =====
    kubectl config use-context "$CLUSTER1_CONTEXT"

    log "Creating secrets for Orderer Org..."

    local ORDERER_MSP="${CRYPTO_DIR}/ordererOrganizations/${ORDERER_ORG}-net/orderers/orderer1.${ORDERER_ORG}-net/msp"
    local ORDERER_TLS="${CRYPTO_DIR}/ordererOrganizations/${ORDERER_ORG}-net/orderers/orderer1.${ORDERER_ORG}-net/tls"

    # Orderer MSP - use key names expected by Bevel chart
    kubectl create secret generic orderer1-msp -n ${ORDERER_ORG}-net \
        --from-file=admincerts="${ORDERER_MSP}/signcerts/orderer1.${ORDERER_ORG}-net-cert.pem" \
        --from-file=cacerts="${ORDERER_MSP}/cacerts/ca.${ORDERER_ORG}-net-cert.pem" \
        --from-file=keystore="$(find_sk ${ORDERER_MSP}/keystore)" \
        --from-file=signcerts="${ORDERER_MSP}/signcerts/orderer1.${ORDERER_ORG}-net-cert.pem" \
        --from-file=tlscacerts="${ORDERER_MSP}/tlscacerts/tlsca.${ORDERER_ORG}-net-cert.pem" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Orderer TLS - use key names expected by Bevel chart
    kubectl create secret generic orderer1-tls -n ${ORDERER_ORG}-net \
        --from-file=cacrt="${ORDERER_TLS}/ca.crt" \
        --from-file=servercrt="${ORDERER_TLS}/server.crt" \
        --from-file=serverkey="${ORDERER_TLS}/server.key" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Genesis block as base64 encoded configmap
    kubectl create configmap genesis-block -n ${ORDERER_ORG}-net \
        --from-file=genesis.block="${BUILD_DIR}/channel-artifacts/genesis.block" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create bevel-vault-script configmap (required by chart)
    kubectl create configmap bevel-vault-script -n ${ORDERER_ORG}-net \
        --from-literal=bevel-vault.sh='#!/bin/sh
# Stub script for kubernetes secret mode
vaultBevelFunc() { echo "Using Kubernetes secrets"; }' \
        --dry-run=client -o yaml | kubectl apply -f -

    # ===== Cluster 1: Org1 =====
    log "Creating secrets for Org1..."

    local PEER0_ORG1_MSP="${CRYPTO_DIR}/peerOrganizations/${ORG1}-net/peers/peer0.${ORG1}-net/msp"
    local PEER0_ORG1_TLS="${CRYPTO_DIR}/peerOrganizations/${ORG1}-net/peers/peer0.${ORG1}-net/tls"
    local ADMIN_ORG1_MSP="${CRYPTO_DIR}/peerOrganizations/${ORG1}-net/users/Admin@${ORG1}-net/msp"

    # Peer0 Org1 MSP
    kubectl create secret generic peer0-msp -n ${ORG1}-net \
        --from-file=admincerts="${ADMIN_ORG1_MSP}/signcerts/Admin@${ORG1}-net-cert.pem" \
        --from-file=cacerts="${PEER0_ORG1_MSP}/cacerts/ca.${ORG1}-net-cert.pem" \
        --from-file=keystore="$(find_sk ${PEER0_ORG1_MSP}/keystore)" \
        --from-file=signcerts="${PEER0_ORG1_MSP}/signcerts/peer0.${ORG1}-net-cert.pem" \
        --from-file=tlscacerts="${PEER0_ORG1_MSP}/tlscacerts/tlsca.${ORG1}-net-cert.pem" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Peer0 Org1 TLS
    kubectl create secret generic peer0-tls -n ${ORG1}-net \
        --from-file=cacrt="${PEER0_ORG1_TLS}/ca.crt" \
        --from-file=servercrt="${PEER0_ORG1_TLS}/server.crt" \
        --from-file=serverkey="${PEER0_ORG1_TLS}/server.key" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Admin user for Org1
    kubectl create secret generic admin-msp -n ${ORG1}-net \
        --from-file=admincerts="${ADMIN_ORG1_MSP}/signcerts/Admin@${ORG1}-net-cert.pem" \
        --from-file=cacerts="${ADMIN_ORG1_MSP}/cacerts/ca.${ORG1}-net-cert.pem" \
        --from-file=keystore="$(find_sk ${ADMIN_ORG1_MSP}/keystore)" \
        --from-file=signcerts="${ADMIN_ORG1_MSP}/signcerts/Admin@${ORG1}-net-cert.pem" \
        --from-file=tlscacerts="${ADMIN_ORG1_MSP}/tlscacerts/tlsca.${ORG1}-net-cert.pem" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create bevel-vault-script configmap for org1
    kubectl create configmap bevel-vault-script -n ${ORG1}-net \
        --from-literal=bevel-vault.sh='#!/bin/sh
vaultBevelFunc() { echo "Using Kubernetes secrets"; }' \
        --dry-run=client -o yaml | kubectl apply -f -

    # Orderer TLS CA for channel operations
    kubectl create configmap peer0-orderer-tls-cacert -n ${ORG1}-net \
        --from-file=cacert="${ORDERER_TLS}/ca.crt" \
        --dry-run=client -o yaml | kubectl apply -f -

    # ===== Cluster 2: Org2 =====
    kubectl config use-context "$CLUSTER2_CONTEXT"

    log "Creating secrets for Org2..."

    local PEER0_ORG2_MSP="${CRYPTO_DIR}/peerOrganizations/${ORG2}-net/peers/peer0.${ORG2}-net/msp"
    local PEER0_ORG2_TLS="${CRYPTO_DIR}/peerOrganizations/${ORG2}-net/peers/peer0.${ORG2}-net/tls"
    local ADMIN_ORG2_MSP="${CRYPTO_DIR}/peerOrganizations/${ORG2}-net/users/Admin@${ORG2}-net/msp"

    # Peer0 Org2 MSP
    kubectl create secret generic peer0-msp -n ${ORG2}-net \
        --from-file=admincerts="${ADMIN_ORG2_MSP}/signcerts/Admin@${ORG2}-net-cert.pem" \
        --from-file=cacerts="${PEER0_ORG2_MSP}/cacerts/ca.${ORG2}-net-cert.pem" \
        --from-file=keystore="$(find_sk ${PEER0_ORG2_MSP}/keystore)" \
        --from-file=signcerts="${PEER0_ORG2_MSP}/signcerts/peer0.${ORG2}-net-cert.pem" \
        --from-file=tlscacerts="${PEER0_ORG2_MSP}/tlscacerts/tlsca.${ORG2}-net-cert.pem" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Peer0 Org2 TLS
    kubectl create secret generic peer0-tls -n ${ORG2}-net \
        --from-file=cacrt="${PEER0_ORG2_TLS}/ca.crt" \
        --from-file=servercrt="${PEER0_ORG2_TLS}/server.crt" \
        --from-file=serverkey="${PEER0_ORG2_TLS}/server.key" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Admin user for Org2
    kubectl create secret generic admin-msp -n ${ORG2}-net \
        --from-file=admincerts="${ADMIN_ORG2_MSP}/signcerts/Admin@${ORG2}-net-cert.pem" \
        --from-file=cacerts="${ADMIN_ORG2_MSP}/cacerts/ca.${ORG2}-net-cert.pem" \
        --from-file=keystore="$(find_sk ${ADMIN_ORG2_MSP}/keystore)" \
        --from-file=signcerts="${ADMIN_ORG2_MSP}/signcerts/Admin@${ORG2}-net-cert.pem" \
        --from-file=tlscacerts="${ADMIN_ORG2_MSP}/tlscacerts/tlsca.${ORG2}-net-cert.pem" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Orderer TLS CA for cross-cluster communication
    kubectl create secret generic orderer-tlsca -n ${ORG2}-net \
        --from-file=cacrt="${ORDERER_TLS}/ca.crt" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Create bevel-vault-script configmap for org2
    kubectl create configmap bevel-vault-script -n ${ORG2}-net \
        --from-literal=bevel-vault.sh='#!/bin/sh
vaultBevelFunc() { echo "Using Kubernetes secrets"; }' \
        --dry-run=client -o yaml | kubectl apply -f -

    # Orderer TLS CA for channel operations
    kubectl create configmap peer0-orderer-tls-cacert -n ${ORG2}-net \
        --from-file=cacert="${ORDERER_TLS}/ca.crt" \
        --dry-run=client -o yaml | kubectl apply -f -

    log "Kubernetes secrets created"
}

deploy_orderer() {
    phase "Phase 4: Deploying Orderer"

    kubectl config use-context "$CLUSTER1_CONTEXT"

    log "Deploying Orderer using Helm..."

    helm upgrade --install orderer1 "${CHARTS_DIR}/fabric-orderernode" \
        --namespace ${ORDERER_ORG}-net \
        --set global.version=${FABRIC_VERSION} \
        --set global.serviceAccountName=default \
        --set global.cluster.provider=gcp \
        --set global.cluster.cloudNativeServices=false \
        --set global.vault.type=kubernetes \
        --set global.proxy.provider=none \
        --set orderer.localMspId=${ORDERER_ORG}MSP \
        --set orderer.tlsStatus=true \
        --set orderer.consensus=raft \
        --set orderer.serviceType=LoadBalancer \
        --set certs.generateCertificates=false \
        --set image.orderer="hyperledger/fabric-orderer" \
        --set image.alpineUtils="ghcr.io/hyperledger/bevel-alpine:latest" \
        --set storage.size=2Gi \
        --set storage.reclaimPolicy=Delete \
        --set storage.volumeBindingMode=WaitForFirstConsumer \
        --set storage.allowedTopologies.enabled=false \
        --wait --timeout 600s

    log "Orderer deployed"

    # Get orderer external IP
    ORDERER_IP=""
    for i in {1..30}; do
        ORDERER_IP=$(kubectl get svc orderer1 -n ${ORDERER_ORG}-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)
        if [ -n "$ORDERER_IP" ]; then
            break
        fi
        sleep 10
    done

    if [ -n "$ORDERER_IP" ]; then
        log "Orderer External IP: ${ORDERER_IP}"
        echo "${ORDERER_IP}" > "${BUILD_DIR}/orderer-ip.txt"
    else
        warn "Orderer external IP not yet available"
    fi
}

deploy_peers() {
    phase "Phase 5: Deploying Peers"

    # ===== Deploy Peer0 Org1 =====
    kubectl config use-context "$CLUSTER1_CONTEXT"

    log "Deploying Peer0 for Org1..."

    helm upgrade --install peer0 "${CHARTS_DIR}/fabric-peernode" \
        --namespace ${ORG1}-net \
        --set global.version=${FABRIC_VERSION} \
        --set global.serviceAccountName=default \
        --set global.cluster.provider=gcp \
        --set global.cluster.cloudNativeServices=false \
        --set global.vault.type=kubernetes \
        --set global.proxy.provider=none \
        --set peer.localMspId=${ORG1}MSP \
        --set peer.tlsStatus=true \
        --set peer.serviceType=LoadBalancer \
        --set peer.couchdb.username=admin \
        --set peer.couchdb.password=adminpw \
        --set certs.generateCertificates=false \
        --set image.peer="hyperledger/fabric-peer" \
        --set image.couchdb="couchdb:3.3.3" \
        --set image.alpineUtils="ghcr.io/hyperledger/bevel-alpine:latest" \
        --set storage.peer=2Gi \
        --set storage.couchdb=2Gi \
        --set storage.reclaimPolicy=Delete \
        --set storage.volumeBindingMode=WaitForFirstConsumer \
        --set storage.allowedTopologies.enabled=false \
        --wait --timeout 600s

    log "Peer0 Org1 deployed"

    # ===== Deploy Peer0 Org2 =====
    kubectl config use-context "$CLUSTER2_CONTEXT"

    log "Deploying Peer0 for Org2..."

    helm upgrade --install peer0 "${CHARTS_DIR}/fabric-peernode" \
        --namespace ${ORG2}-net \
        --set global.version=${FABRIC_VERSION} \
        --set global.serviceAccountName=default \
        --set global.cluster.provider=gcp \
        --set global.cluster.cloudNativeServices=false \
        --set global.vault.type=kubernetes \
        --set global.proxy.provider=none \
        --set peer.localMspId=${ORG2}MSP \
        --set peer.tlsStatus=true \
        --set peer.serviceType=LoadBalancer \
        --set peer.couchdb.username=admin \
        --set peer.couchdb.password=adminpw \
        --set certs.generateCertificates=false \
        --set image.peer="hyperledger/fabric-peer" \
        --set image.couchdb="couchdb:3.3.3" \
        --set image.alpineUtils="ghcr.io/hyperledger/bevel-alpine:latest" \
        --set storage.peer=2Gi \
        --set storage.couchdb=2Gi \
        --set storage.reclaimPolicy=Delete \
        --set storage.volumeBindingMode=WaitForFirstConsumer \
        --set storage.allowedTopologies.enabled=false \
        --wait --timeout 600s

    log "Peer0 Org2 deployed"
}

create_channel() {
    phase "Phase 6: Creating Channel using osnadmin (Fabric 2.5)"

    kubectl config use-context "$CLUSTER1_CONTEXT"

    log "Creating channel ${CHANNEL_NAME} using osnadmin API..."

    # Get orderer external IP
    ORDERER_IP=$(kubectl get svc orderer1 -n ${ORDERER_ORG}-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
    if [ -z "$ORDERER_IP" ]; then
        error "Orderer external IP not available"
    fi
    log "Orderer IP: ${ORDERER_IP}"

    # Orderer TLS certificates for osnadmin
    local ORDERER_TLS="${CRYPTO_DIR}/ordererOrganizations/${ORDERER_ORG}-net/orderers/orderer1.${ORDERER_ORG}-net/tls"
    local ORDERER_ADMIN_TLS="${CRYPTO_DIR}/ordererOrganizations/${ORDERER_ORG}-net/users/Admin@${ORDERER_ORG}-net/tls"

    # For osnadmin, we can use the orderer's TLS certs (mutual TLS)
    # Create channel genesis block configmap
    kubectl create configmap ${CHANNEL_NAME}-genesis -n ${ORDERER_ORG}-net \
        --from-file=genesis.block="${BUILD_DIR}/channel-artifacts/${CHANNEL_NAME}_genesis.block" \
        --dry-run=client -o yaml | kubectl apply -f -

    # Use osnadmin via a Kubernetes job to join the orderer to the channel
    log "Creating osnadmin job to join orderer to channel..."

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: osnadmin-channel-join
  namespace: ${ORDERER_ORG}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: orderer-tls
        secret:
          secretName: orderer1-tls
      - name: channel-genesis
        configMap:
          name: ${CHANNEL_NAME}-genesis
      containers:
      - name: osnadmin
        image: hyperledger/fabric-tools:${FABRIC_VERSION}
        command: ["sh", "-c"]
        args:
        - |
          echo "Joining orderer to channel ${CHANNEL_NAME}..."

          # Check if channel already exists
          CHANNEL_LIST=\$(osnadmin channel list -o orderer1:7055 \
            --ca-file /tls/cacrt \
            --client-cert /tls/servercrt \
            --client-key /tls/serverkey 2>&1)

          if echo "\$CHANNEL_LIST" | grep -q "${CHANNEL_NAME}"; then
            echo "Channel ${CHANNEL_NAME} already exists on orderer"
          else
            echo "Creating channel ${CHANNEL_NAME}..."
            osnadmin channel join \
              --channelID ${CHANNEL_NAME} \
              --config-block /genesis/genesis.block \
              -o orderer1:7055 \
              --ca-file /tls/cacrt \
              --client-cert /tls/servercrt \
              --client-key /tls/serverkey
          fi

          echo "Channel list:"
          osnadmin channel list -o orderer1:7055 \
            --ca-file /tls/cacrt \
            --client-cert /tls/servercrt \
            --client-key /tls/serverkey
        volumeMounts:
        - name: orderer-tls
          mountPath: /tls
        - name: channel-genesis
          mountPath: /genesis
EOF

    # Wait for job to complete
    log "Waiting for osnadmin job to complete..."
    kubectl wait --for=condition=complete job/osnadmin-channel-join -n ${ORDERER_ORG}-net --timeout=120s || {
        kubectl logs job/osnadmin-channel-join -n ${ORDERER_ORG}-net
        error "osnadmin job failed"
    }

    kubectl logs job/osnadmin-channel-join -n ${ORDERER_ORG}-net

    log "Channel ${CHANNEL_NAME} created on orderer"
}

join_channel() {
    phase "Phase 7: Joining Peers to Channel"

    # Get orderer external IP
    kubectl config use-context "$CLUSTER1_CONTEXT"
    ORDERER_IP=$(kubectl get svc orderer1 -n ${ORDERER_ORG}-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
    log "Orderer IP for peer join: ${ORDERER_IP}"

    # ===== Join Peer0 Org1 =====
    log "Joining Peer0 Org1 to channel..."

    # Delete old job if exists
    kubectl delete job peer0-join-channel -n ${ORG1}-net --ignore-not-found

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: peer0-join-channel
  namespace: ${ORG1}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: peer-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      containers:
      - name: join-channel
        image: hyperledger/fabric-tools:${FABRIC_VERSION}
        command: ["sh", "-c"]
        args:
        - |
          echo "Setting up MSP..."
          mkdir -p /crypto/msp/admincerts /crypto/msp/cacerts /crypto/msp/keystore /crypto/msp/signcerts /crypto/msp/tlscacerts
          cp /msp/admincerts /crypto/msp/admincerts/admin.crt
          cp /msp/cacerts /crypto/msp/cacerts/ca.crt
          cp /msp/keystore /crypto/msp/keystore/server.key
          cp /msp/signcerts /crypto/msp/signcerts/server.crt
          cp /msp/tlscacerts /crypto/msp/tlscacerts/tlsca.crt

          export CORE_PEER_LOCALMSPID=${ORG1}MSP
          export CORE_PEER_MSPCONFIGPATH=/crypto/msp
          export CORE_PEER_ADDRESS=peer0:7051
          export CORE_PEER_TLS_ENABLED=true
          export CORE_PEER_TLS_ROOTCERT_FILE=/tls/cacrt

          echo "Fetching genesis block from orderer..."
          peer channel fetch oldest ${CHANNEL_NAME}.block -c ${CHANNEL_NAME} \
            -o ${ORDERER_IP}:7050 --tls \
            --cafile /orderer-tls/cacert \
            --tlsHostnameOverride orderer1.${ORDERER_ORG}-net

          echo "Checking if already joined..."
          JOINED=\$(peer channel list 2>&1)
          if echo "\$JOINED" | grep -q "${CHANNEL_NAME}"; then
            echo "Peer already joined to channel ${CHANNEL_NAME}"
          else
            echo "Joining channel..."
            peer channel join -b ${CHANNEL_NAME}.block
          fi

          echo "Channel list:"
          peer channel list
        env:
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: peer-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
EOF

    log "Waiting for Peer0 Org1 join job..."
    kubectl wait --for=condition=complete job/peer0-join-channel -n ${ORG1}-net --timeout=180s || {
        kubectl logs job/peer0-join-channel -n ${ORG1}-net
        warn "Peer0 Org1 join job may have failed"
    }
    kubectl logs job/peer0-join-channel -n ${ORG1}-net
    log "Peer0 Org1 joined channel"

    # ===== Join Peer0 Org2 =====
    kubectl config use-context "$CLUSTER2_CONTEXT"
    log "Joining Peer0 Org2 to channel..."

    # Delete old job if exists
    kubectl delete job peer0-join-channel -n ${ORG2}-net --ignore-not-found

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: peer0-join-channel
  namespace: ${ORG2}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: peer-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      containers:
      - name: join-channel
        image: hyperledger/fabric-tools:${FABRIC_VERSION}
        command: ["sh", "-c"]
        args:
        - |
          echo "Setting up MSP..."
          mkdir -p /crypto/msp/admincerts /crypto/msp/cacerts /crypto/msp/keystore /crypto/msp/signcerts /crypto/msp/tlscacerts
          cp /msp/admincerts /crypto/msp/admincerts/admin.crt
          cp /msp/cacerts /crypto/msp/cacerts/ca.crt
          cp /msp/keystore /crypto/msp/keystore/server.key
          cp /msp/signcerts /crypto/msp/signcerts/server.crt
          cp /msp/tlscacerts /crypto/msp/tlscacerts/tlsca.crt

          export CORE_PEER_LOCALMSPID=${ORG2}MSP
          export CORE_PEER_MSPCONFIGPATH=/crypto/msp
          export CORE_PEER_ADDRESS=peer0:7051
          export CORE_PEER_TLS_ENABLED=true
          export CORE_PEER_TLS_ROOTCERT_FILE=/tls/cacrt

          echo "Fetching genesis block from orderer..."
          peer channel fetch oldest ${CHANNEL_NAME}.block -c ${CHANNEL_NAME} \
            -o ${ORDERER_IP}:7050 --tls \
            --cafile /orderer-tls/cacert \
            --tlsHostnameOverride orderer1.${ORDERER_ORG}-net

          echo "Checking if already joined..."
          JOINED=\$(peer channel list 2>&1)
          if echo "\$JOINED" | grep -q "${CHANNEL_NAME}"; then
            echo "Peer already joined to channel ${CHANNEL_NAME}"
          else
            echo "Joining channel..."
            peer channel join -b ${CHANNEL_NAME}.block
          fi

          echo "Channel list:"
          peer channel list
        env:
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: peer-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
EOF

    log "Waiting for Peer0 Org2 join job..."
    kubectl wait --for=condition=complete job/peer0-join-channel -n ${ORG2}-net --timeout=180s || {
        kubectl logs job/peer0-join-channel -n ${ORG2}-net
        warn "Peer0 Org2 join job may have failed"
    }
    kubectl logs job/peer0-join-channel -n ${ORG2}-net
    log "Peer0 Org2 joined channel"
}

check_status() {
    phase "Deployment Status"

    echo ""
    echo "=== Cluster 1 (Orderer + Org1) ==="
    kubectl config use-context "$CLUSTER1_CONTEXT"
    echo ""
    echo "Namespace: ${ORDERER_ORG}-net"
    kubectl get pods -n ${ORDERER_ORG}-net
    echo ""
    echo "Namespace: ${ORG1}-net"
    kubectl get pods -n ${ORG1}-net

    echo ""
    echo "=== Cluster 2 (Org2) ==="
    kubectl config use-context "$CLUSTER2_CONTEXT"
    echo ""
    echo "Namespace: ${ORG2}-net"
    kubectl get pods -n ${ORG2}-net

    echo ""
    echo "=== External Services ==="
    kubectl config use-context "$CLUSTER1_CONTEXT"
    echo "Orderer:"
    kubectl get svc -n ${ORDERER_ORG}-net -o wide | grep -i loadbalancer || echo "  No LoadBalancer services"
    echo "Org1 Peer:"
    kubectl get svc -n ${ORG1}-net -o wide | grep -i loadbalancer || echo "  No LoadBalancer services"

    kubectl config use-context "$CLUSTER2_CONTEXT"
    echo "Org2 Peer:"
    kubectl get svc -n ${ORG2}-net -o wide | grep -i loadbalancer || echo "  No LoadBalancer services"
}

cleanup() {
    phase "Cleanup"

    read -p "Are you sure you want to delete all Fabric resources? (yes/no): " confirm
    if [ "$confirm" != "yes" ]; then
        echo "Cleanup cancelled"
        return
    fi

    log "Cleaning up Cluster 1..."
    kubectl config use-context "$CLUSTER1_CONTEXT"
    helm uninstall orderer1 -n ${ORDERER_ORG}-net 2>/dev/null || true
    helm uninstall peer0 -n ${ORG1}-net 2>/dev/null || true
    helm uninstall create-channel -n ${ORG1}-net 2>/dev/null || true
    helm uninstall join-channel-org1 -n ${ORG1}-net 2>/dev/null || true
    kubectl delete namespace ${ORDERER_ORG}-net --ignore-not-found
    kubectl delete namespace ${ORG1}-net --ignore-not-found

    log "Cleaning up Cluster 2..."
    kubectl config use-context "$CLUSTER2_CONTEXT"
    helm uninstall peer0 -n ${ORG2}-net 2>/dev/null || true
    helm uninstall join-channel-org2 -n ${ORG2}-net 2>/dev/null || true
    kubectl delete namespace ${ORG2}-net --ignore-not-found

    log "Cleaning up local files..."
    rm -rf "${BUILD_DIR}"

    log "Cleanup completed"
}

usage() {
    echo "Usage: $0 [COMMAND]"
    echo ""
    echo "Commands:"
    echo "  deploy      Full deployment (all phases)"
    echo "  crypto      Generate crypto materials only"
    echo "  network     Deploy network components only"
    echo "  channel     Create and join channel"
    echo "  status      Check deployment status"
    echo "  cleanup     Remove all resources"
    echo "  help        Show this help"
}

main() {
    print_banner

    case "${1:-deploy}" in
        deploy)
            check_prerequisites
            create_namespaces
            generate_crypto_materials
            create_k8s_secrets
            deploy_orderer
            deploy_peers
            create_channel
            join_channel
            check_status
            log "Deployment completed successfully!"
            ;;
        crypto)
            generate_crypto_materials
            ;;
        network)
            check_prerequisites
            create_namespaces
            create_k8s_secrets
            deploy_orderer
            deploy_peers
            ;;
        channel)
            create_channel
            join_channel
            ;;
        status)
            check_status
            ;;
        cleanup)
            cleanup
            ;;
        help|--help|-h)
            usage
            ;;
        *)
            error "Unknown command: $1"
            ;;
    esac
}

main "$@"
