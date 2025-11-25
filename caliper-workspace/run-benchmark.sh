#!/bin/bash

# Hyperledger Caliper Benchmark Runner for Bevel-deployed Fabric Network

set -e

echo "=============================================="
echo "Hyperledger Caliper Benchmark (Bevel Network)"
echo "=============================================="

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

NETWORK_CONFIG="networks/fabric-network.yaml"
BENCHMARK_CONFIG="benchmarks/config.yaml"
REPORT_NAME="report-$(date +%Y%m%d-%H%M%S).html"

usage() {
    echo "Usage: $0 [OPTIONS]"
    echo ""
    echo "Options:"
    echo "  -n, --network FILE    Network config (default: $NETWORK_CONFIG)"
    echo "  -b, --benchmark FILE  Benchmark config (default: $BENCHMARK_CONFIG)"
    echo "  -o, --output FILE     Report filename"
    echo "  -h, --help            Show help"
}

while [[ $# -gt 0 ]]; do
    case $1 in
        -n|--network) NETWORK_CONFIG="$2"; shift 2 ;;
        -b|--benchmark) BENCHMARK_CONFIG="$2"; shift 2 ;;
        -o|--output) REPORT_NAME="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo -e "${RED}Unknown: $1${NC}"; usage; exit 1 ;;
    esac
done

cd "$SCRIPT_DIR"

# Install dependencies if needed
if [ ! -d "node_modules" ]; then
    echo -e "${YELLOW}Installing dependencies...${NC}"
    npm install
fi

# Bind Caliper to Fabric
echo -e "${YELLOW}Binding Caliper to Fabric 2.5...${NC}"
npx caliper bind --caliper-bind-sut fabric:2.5

# Run benchmark
echo -e "${BLUE}Starting benchmark...${NC}"
npx caliper launch manager \
    --caliper-workspace . \
    --caliper-benchconfig "${BENCHMARK_CONFIG}" \
    --caliper-networkconfig "${NETWORK_CONFIG}" \
    --caliper-report-path "${REPORT_NAME}" \
    --caliper-flow-only-test \
    --caliper-fabric-gateway-enabled \
    --caliper-fabric-gateway-discovery

echo -e "${GREEN}Benchmark complete! Report: ${REPORT_NAME}${NC}"
