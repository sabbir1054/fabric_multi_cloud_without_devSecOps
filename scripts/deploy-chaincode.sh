#!/bin/bash

##############################################################################################
# Chaincode Deployment Script for Multi-Cloud Fabric Network
# Deploys SensorRankingChaincode using standard lifecycle (embedded pattern)
##############################################################################################

set -e

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${PROJECT_DIR}/build"
CHAINCODE_DIR="${PROJECT_DIR}/chaincode-typescript"
CRYPTO_DIR="${BUILD_DIR}/crypto-config"

# GKE Configuration
CLUSTER1_CONTEXT="gke_sabbir-thesis_asia-south1-a_cloud1-org1"
CLUSTER2_CONTEXT="gke_sabbir-thesis_asia-south1-b_cloud2-org2"

# Chaincode Configuration
CC_NAME="sensorcc"
CC_VERSION="1.0"
CC_SEQUENCE="3"  # Increment this if chaincode is already committed
CC_LABEL="${CC_NAME}_${CC_VERSION}"
CHANNEL_NAME="sensorchannel"

# Organization names
ORG1="org1"
ORG2="org2"

# Orderer info
ORDERER_ORG="ordererorg"

log() { echo -e "${GREEN}[$(date +'%H:%M:%S')]${NC} $1"; }
warn() { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }
info() { echo -e "${BLUE}[INFO]${NC} $1"; }

print_banner() {
    echo -e "${BLUE}"
    echo "╔══════════════════════════════════════════════════════════════╗"
    echo "║          Chaincode Deployment (Standard Lifecycle)           ║"
    echo "║                                                              ║"
    echo "║   Chaincode: ${CC_NAME} v${CC_VERSION}                                 ║"
    echo "║   Channel: ${CHANNEL_NAME}                                       ║"
    echo "╚══════════════════════════════════════════════════════════════╝"
    echo -e "${NC}"
}

get_orderer_ip() {
    kubectl config use-context "$CLUSTER1_CONTEXT" >/dev/null 2>&1
    ORDERER_IP=$(kubectl get svc orderer1 -n ${ORDERER_ORG}-net -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
    if [ -z "$ORDERER_IP" ]; then
        error "Cannot get orderer IP"
    fi
    log "Orderer IP: ${ORDERER_IP}"
}

package_chaincode() {
    log "Packaging chaincode..."

    mkdir -p "${BUILD_DIR}/chaincode-package"
    cd "${CHAINCODE_DIR}"

    # Build TypeScript if needed
    if [ -f "package.json" ]; then
        log "Building TypeScript chaincode..."
        npm install
        npm run build 2>/dev/null || true
    fi

    # Create chaincode package - EXCLUDE node_modules (peer will install dependencies)
    cd "${PROJECT_DIR}"

    # Create a tar.gz of the chaincode source excluding node_modules
    tar -czf "${BUILD_DIR}/chaincode-package/${CC_NAME}.tar.gz" \
        --exclude='node_modules' \
        --exclude='.git' \
        --exclude='*.log' \
        -C "${CHAINCODE_DIR}" .

    # Show package size
    ls -lh "${BUILD_DIR}/chaincode-package/${CC_NAME}.tar.gz"

    log "Chaincode packaged: ${BUILD_DIR}/chaincode-package/${CC_NAME}.tar.gz"
}

install_chaincode_org1() {
    log "Installing chaincode on Org1 peer..."

    kubectl config use-context "$CLUSTER1_CONTEXT"

    # Delete old jobs
    kubectl delete job install-chaincode -n ${ORG1}-net --ignore-not-found

    # Create configmap with chaincode source
    kubectl delete configmap chaincode-source -n ${ORG1}-net --ignore-not-found
    kubectl create configmap chaincode-source -n ${ORG1}-net \
        --from-file=chaincode.tar.gz="${BUILD_DIR}/chaincode-package/${CC_NAME}.tar.gz"

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: install-chaincode
  namespace: ${ORG1}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: chaincode-source
        configMap:
          name: chaincode-source
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          # Extract and package chaincode
          mkdir -p /tmp/chaincode
          cd /tmp/chaincode
          tar -xzf /chaincode/chaincode.tar.gz

          # Create chaincode package
          cd /tmp
          peer lifecycle chaincode package ${CC_NAME}.tar.gz \
            --path /tmp/chaincode \
            --lang node \
            --label ${CC_LABEL}

          echo "=== Installing chaincode ==="
          peer lifecycle chaincode install ${CC_NAME}.tar.gz

          echo "=== Query installed ==="
          peer lifecycle chaincode queryinstalled
        env:
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: CC_LABEL
          value: "${CC_LABEL}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: chaincode-source
          mountPath: /chaincode
EOF

    log "Waiting for chaincode installation on Org1..."
    kubectl wait --for=condition=complete job/install-chaincode -n ${ORG1}-net --timeout=300s || {
        kubectl logs job/install-chaincode -n ${ORG1}-net
        error "Chaincode installation failed on Org1"
    }

    kubectl logs job/install-chaincode -n ${ORG1}-net

    # Get package ID - handle both fresh install and "already installed" cases
    PACKAGE_ID=$(kubectl logs job/install-chaincode -n ${ORG1}-net 2>/dev/null | grep -oP "${CC_LABEL}:[a-f0-9]{64}" | head -1)
    if [ -z "$PACKAGE_ID" ]; then
        # Fallback: try to extract from "Package ID:" line
        PACKAGE_ID=$(kubectl logs job/install-chaincode -n ${ORG1}-net 2>/dev/null | grep "Package ID:" | grep -oP "${CC_LABEL}:[a-f0-9]{64}" | head -1)
    fi

    if [ -z "$PACKAGE_ID" ]; then
        error "Failed to extract Package ID from installation logs"
    fi

    echo "$PACKAGE_ID" > "${BUILD_DIR}/package-id.txt"
    log "Package ID: ${PACKAGE_ID}"
}

install_chaincode_org2() {
    log "Installing chaincode on Org2 peer..."

    kubectl config use-context "$CLUSTER2_CONTEXT"

    # Delete old jobs
    kubectl delete job install-chaincode -n ${ORG2}-net --ignore-not-found

    # Create configmap with chaincode source
    kubectl delete configmap chaincode-source -n ${ORG2}-net --ignore-not-found
    kubectl create configmap chaincode-source -n ${ORG2}-net \
        --from-file=chaincode.tar.gz="${BUILD_DIR}/chaincode-package/${CC_NAME}.tar.gz"

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: install-chaincode
  namespace: ${ORG2}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: chaincode-source
        configMap:
          name: chaincode-source
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          # Extract and package chaincode
          mkdir -p /tmp/chaincode
          cd /tmp/chaincode
          tar -xzf /chaincode/chaincode.tar.gz

          # Create chaincode package
          cd /tmp
          peer lifecycle chaincode package ${CC_NAME}.tar.gz \
            --path /tmp/chaincode \
            --lang node \
            --label ${CC_LABEL}

          echo "=== Installing chaincode ==="
          peer lifecycle chaincode install ${CC_NAME}.tar.gz

          echo "=== Query installed ==="
          peer lifecycle chaincode queryinstalled
        env:
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: CC_LABEL
          value: "${CC_LABEL}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: chaincode-source
          mountPath: /chaincode
EOF

    log "Waiting for chaincode installation on Org2..."
    kubectl wait --for=condition=complete job/install-chaincode -n ${ORG2}-net --timeout=300s || {
        kubectl logs job/install-chaincode -n ${ORG2}-net
        error "Chaincode installation failed on Org2"
    }

    kubectl logs job/install-chaincode -n ${ORG2}-net
}

approve_chaincode_org1() {
    log "Approving chaincode for Org1..."

    kubectl config use-context "$CLUSTER1_CONTEXT"

    PACKAGE_ID=$(cat "${BUILD_DIR}/package-id.txt")

    kubectl delete job approve-chaincode -n ${ORG1}-net --ignore-not-found

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: approve-chaincode
  namespace: ${ORG1}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          echo "=== Approving chaincode with OR policy ==="
          peer lifecycle chaincode approveformyorg \
            -o ${ORDERER_IP}:7050 \
            --tls --cafile /orderer-tls/cacert \
            --ordererTLSHostnameOverride orderer1.${ORDERER_ORG}-net \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME} \
            --version ${CC_VERSION} \
            --package-id ${PACKAGE_ID} \
            --sequence ${CC_SEQUENCE} \
            --signature-policy "OR('org1MSP.member','org2MSP.member')"

          echo "=== Check commit readiness ==="
          peer lifecycle chaincode checkcommitreadiness \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME} \
            --version ${CC_VERSION} \
            --sequence ${CC_SEQUENCE} \
            --signature-policy "OR('org1MSP.member','org2MSP.member')" \
            --output json
        env:
        - name: ORDERER_IP
          value: "${ORDERER_IP}"
        - name: ORDERER_ORG
          value: "${ORDERER_ORG}"
        - name: CHANNEL_NAME
          value: "${CHANNEL_NAME}"
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: CC_VERSION
          value: "${CC_VERSION}"
        - name: CC_SEQUENCE
          value: "${CC_SEQUENCE}"
        - name: PACKAGE_ID
          value: "${PACKAGE_ID}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
EOF

    log "Waiting for chaincode approval on Org1..."
    kubectl wait --for=condition=complete job/approve-chaincode -n ${ORG1}-net --timeout=180s || {
        kubectl logs job/approve-chaincode -n ${ORG1}-net
        error "Chaincode approval failed on Org1"
    }

    kubectl logs job/approve-chaincode -n ${ORG1}-net
}

approve_chaincode_org2() {
    log "Approving chaincode for Org2..."

    kubectl config use-context "$CLUSTER2_CONTEXT"

    PACKAGE_ID=$(cat "${BUILD_DIR}/package-id.txt")

    kubectl delete job approve-chaincode -n ${ORG2}-net --ignore-not-found

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: approve-chaincode
  namespace: ${ORG2}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          echo "=== Approving chaincode with OR policy ==="
          peer lifecycle chaincode approveformyorg \
            -o ${ORDERER_IP}:7050 \
            --tls --cafile /orderer-tls/cacert \
            --ordererTLSHostnameOverride orderer1.${ORDERER_ORG}-net \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME} \
            --version ${CC_VERSION} \
            --package-id ${PACKAGE_ID} \
            --sequence ${CC_SEQUENCE} \
            --signature-policy "OR('org1MSP.member','org2MSP.member')"

          echo "=== Check commit readiness ==="
          peer lifecycle chaincode checkcommitreadiness \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME} \
            --version ${CC_VERSION} \
            --sequence ${CC_SEQUENCE} \
            --signature-policy "OR('org1MSP.member','org2MSP.member')" \
            --output json
        env:
        - name: ORDERER_IP
          value: "${ORDERER_IP}"
        - name: ORDERER_ORG
          value: "${ORDERER_ORG}"
        - name: CHANNEL_NAME
          value: "${CHANNEL_NAME}"
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: CC_VERSION
          value: "${CC_VERSION}"
        - name: CC_SEQUENCE
          value: "${CC_SEQUENCE}"
        - name: PACKAGE_ID
          value: "${PACKAGE_ID}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
EOF

    log "Waiting for chaincode approval on Org2..."
    kubectl wait --for=condition=complete job/approve-chaincode -n ${ORG2}-net --timeout=180s || {
        kubectl logs job/approve-chaincode -n ${ORG2}-net
        error "Chaincode approval failed on Org2"
    }

    kubectl logs job/approve-chaincode -n ${ORG2}-net
}

commit_chaincode() {
    log "Committing chaincode definition..."

    kubectl config use-context "$CLUSTER1_CONTEXT"

    kubectl delete job commit-chaincode -n ${ORG1}-net --ignore-not-found

    # Commit requires endorsements from MAJORITY of orgs (both org1 and org2 peers)
    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: commit-chaincode
  namespace: ${ORG1}-net
spec:
  backoffLimit: 3
  template:
    spec:
      restartPolicy: OnFailure
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      - name: org2-peer-tls
        configMap:
          name: org2-peer-tls-ca
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          echo "=== Committing chaincode with MAJORITY endorsement (both peers) ==="
          peer lifecycle chaincode commit \
            -o ${ORDERER_IP}:7050 \
            --tls --cafile /orderer-tls/cacert \
            --ordererTLSHostnameOverride orderer1.${ORDERER_ORG}-net \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME} \
            --version ${CC_VERSION} \
            --sequence ${CC_SEQUENCE} \
            --signature-policy "OR('org1MSP.member','org2MSP.member')" \
            --peerAddresses peer0.${ORG1}-net:7051 \
            --tlsRootCertFiles /tls/cacrt \
            --peerAddresses peer0.${ORG2}-net:7051 \
            --tlsRootCertFiles /org2-tls/cacrt

          echo "=== Query committed ==="
          peer lifecycle chaincode querycommitted \
            --channelID ${CHANNEL_NAME} \
            --name ${CC_NAME}
        env:
        - name: ORDERER_IP
          value: "${ORDERER_IP}"
        - name: ORDERER_ORG
          value: "${ORDERER_ORG}"
        - name: CHANNEL_NAME
          value: "${CHANNEL_NAME}"
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: CC_VERSION
          value: "${CC_VERSION}"
        - name: CC_SEQUENCE
          value: "${CC_SEQUENCE}"
        - name: ORG1
          value: "${ORG1}"
        - name: ORG2
          value: "${ORG2}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
        - name: org2-peer-tls
          mountPath: /org2-tls
EOF

    log "Waiting for chaincode commit..."
    kubectl wait --for=condition=complete job/commit-chaincode -n ${ORG1}-net --timeout=180s || {
        kubectl logs job/commit-chaincode -n ${ORG1}-net
        error "Chaincode commit failed"
    }

    kubectl logs job/commit-chaincode -n ${ORG1}-net
}

test_chaincode() {
    log "Testing chaincode..."

    kubectl config use-context "$CLUSTER1_CONTEXT"

    kubectl delete job test-chaincode -n ${ORG1}-net --ignore-not-found

    cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: test-chaincode
  namespace: ${ORG1}-net
spec:
  backoffLimit: 1
  template:
    spec:
      restartPolicy: Never
      serviceAccountName: default
      volumes:
      - name: admin-msp
        secret:
          secretName: admin-msp
      - name: peer-tls
        secret:
          secretName: peer0-tls
      - name: orderer-tls
        configMap:
          name: peer0-orderer-tls-cacert
      containers:
      - name: cli
        image: hyperledger/fabric-tools:2.5.4
        command: ["sh", "-c"]
        args:
        - |
          echo "=== Setting up MSP ==="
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

          echo "=== Testing chaincode invocation ==="
          peer chaincode invoke \
            -o ${ORDERER_IP}:7050 \
            --tls --cafile /orderer-tls/cacert \
            --ordererTLSHostnameOverride orderer1.${ORDERER_ORG}-net \
            -C ${CHANNEL_NAME} \
            -n ${CC_NAME} \
            -c '{"function":"InitLedger","Args":[]}'

          sleep 5

          echo "=== Testing chaincode query ==="
          peer chaincode query \
            -C ${CHANNEL_NAME} \
            -n ${CC_NAME} \
            -c '{"function":"GetAllAssets","Args":[]}'
        env:
        - name: ORDERER_IP
          value: "${ORDERER_IP}"
        - name: ORDERER_ORG
          value: "${ORDERER_ORG}"
        - name: CHANNEL_NAME
          value: "${CHANNEL_NAME}"
        - name: CC_NAME
          value: "${CC_NAME}"
        - name: FABRIC_LOGGING_SPEC
          value: "INFO"
        volumeMounts:
        - name: admin-msp
          mountPath: /msp
        - name: peer-tls
          mountPath: /tls
        - name: orderer-tls
          mountPath: /orderer-tls
EOF

    log "Waiting for chaincode test..."
    sleep 20
    kubectl logs job/test-chaincode -n ${ORG1}-net || true

    log "Chaincode test completed"
}

cleanup_jobs() {
    log "Cleaning up completed jobs..."

    kubectl config use-context "$CLUSTER1_CONTEXT"
    kubectl delete job install-chaincode approve-chaincode commit-chaincode test-chaincode -n ${ORG1}-net --ignore-not-found

    kubectl config use-context "$CLUSTER2_CONTEXT"
    kubectl delete job install-chaincode approve-chaincode -n ${ORG2}-net --ignore-not-found
}

usage() {
    echo "Usage: $0 [COMMAND]"
    echo ""
    echo "Commands:"
    echo "  deploy      Full chaincode deployment"
    echo "  package     Package chaincode only"
    echo "  install     Install chaincode on peers"
    echo "  approve     Approve chaincode on both orgs"
    echo "  commit      Commit chaincode definition"
    echo "  test        Test chaincode invocation"
    echo "  cleanup     Cleanup completed jobs"
    echo "  help        Show this help"
}

main() {
    print_banner
    get_orderer_ip

    case "${1:-deploy}" in
        deploy)
            package_chaincode
            install_chaincode_org1
            install_chaincode_org2
            approve_chaincode_org1
            approve_chaincode_org2
            commit_chaincode
            test_chaincode
            log "Chaincode deployment completed!"
            ;;
        package)
            package_chaincode
            ;;
        install)
            install_chaincode_org1
            install_chaincode_org2
            ;;
        approve)
            approve_chaincode_org1
            approve_chaincode_org2
            ;;
        commit)
            commit_chaincode
            ;;
        test)
            test_chaincode
            ;;
        cleanup)
            cleanup_jobs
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
