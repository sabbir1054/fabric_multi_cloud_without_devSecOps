
┌──(sabbir㉿kali)-[~/PROJECTS/thesis/multicloud_without_devSecOps]
└─$ ./scripts/deploy-chaincode.sh 

╔══════════════════════════════════════════════════════════════╗
║          Chaincode Deployment (Standard Lifecycle)           ║
║                                                              ║
║   Chaincode: sensorcc v1.0                                 ║
║   Channel: sensorchannel                                       ║
╚══════════════════════════════════════════════════════════════╝

[05:33:30] Orderer IP: 35.200.196.220
[05:33:30] Packaging chaincode...
[05:33:30] Building TypeScript chaincode...

up to date, audited 205 packages in 2s

40 packages are looking for funding
  run `npm fund` for details

4 vulnerabilities (1 low, 2 moderate, 1 high)

To address all issues, run:
  npm audit fix

Run `npm audit` for details.

> asset-transfer-basic@1.0.0 build
> tsc

-rw-rw-r-- 1 sabbir sabbir 33K Nov 25 05:33 /home/sabbir/PROJECTS/thesis/multicloud_without_devSecOps/build/chaincode-package/sensorcc.tar.gz
[05:33:34] Chaincode packaged: /home/sabbir/PROJECTS/thesis/multicloud_without_devSecOps/build/chaincode-package/sensorcc.tar.gz
[05:33:34] Installing chaincode on Org1 peer...
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".
job.batch "install-chaincode" deleted
configmap "chaincode-source" deleted
configmap/chaincode-source created
job.batch/install-chaincode created
[05:33:38] Waiting for chaincode installation on Org1...
job.batch/install-chaincode condition met
=== Setting up MSP ===
=== Installing chaincode ===
Error: chaincode install failed with status: 500 - failed to invoke backing implementation of 'InstallChaincode': chaincode already successfully installed (package ID 'sensorcc_1.0:c7c867d7f2dbda04eb7ccd90e936291f6115412ce6a05a25a7cc03b2b1c40fc3')
=== Query installed ===
Installed chaincodes on peer:
Package ID: sensorcc_1.0:c7c867d7f2dbda04eb7ccd90e936291f6115412ce6a05a25a7cc03b2b1c40fc3, Label: sensorcc_1.0
[05:33:43] Package ID: sensorcc_1.0:c7c867d7f2dbda04eb7ccd90e936291f6115412ce6a05a25a7cc03b2b1c40fc3
[05:33:43] Installing chaincode on Org2 peer...
Switched to context "gke_sabbir-thesis_asia-south1-b_cloud2-org2".
job.batch "install-chaincode" deleted
configmap "chaincode-source" deleted
configmap/chaincode-source created
job.batch/install-chaincode created
[05:33:47] Waiting for chaincode installation on Org2...
job.batch/install-chaincode condition met
=== Setting up MSP ===
=== Installing chaincode ===
Error: chaincode install failed with status: 500 - failed to invoke backing implementation of 'InstallChaincode': chaincode already successfully installed (package ID 'sensorcc_1.0:c7c867d7f2dbda04eb7ccd90e936291f6115412ce6a05a25a7cc03b2b1c40fc3')
=== Query installed ===
Installed chaincodes on peer:
Package ID: sensorcc_1.0:c7c867d7f2dbda04eb7ccd90e936291f6115412ce6a05a25a7cc03b2b1c40fc3, Label: sensorcc_1.0
[05:33:52] Approving chaincode for Org1...
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".
job.batch "approve-chaincode" deleted
job.batch/approve-chaincode created
[05:33:56] Waiting for chaincode approval on Org1...
job.batch/approve-chaincode condition met
=== Setting up MSP ===
=== Approving chaincode with OR policy ===
2025-11-25 13:33:59.286 UTC 0001 INFO [chaincodeCmd] ClientWait -> txid [5fcb70c5382b9a2327d7a3a6a8a6a44e8dbfbdc5b8edc3215269c4e141d77f56] committed with status (VALID) at peer0:7051
=== Check commit readiness ===
{
        "approvals": {
                "org1MSP": true,
                "org2MSP": false
        }
}
[05:34:03] Approving chaincode for Org2...
Switched to context "gke_sabbir-thesis_asia-south1-b_cloud2-org2".
job.batch "approve-chaincode" deleted
job.batch/approve-chaincode created
[05:34:06] Waiting for chaincode approval on Org2...
job.batch/approve-chaincode condition met
=== Setting up MSP ===
=== Approving chaincode with OR policy ===
2025-11-25 13:34:09.212 UTC 0001 INFO [chaincodeCmd] ClientWait -> txid [ff27a149b0d3ab6f7ad7968096d37651fe6892ae2711312e1deff16b7d95533f] committed with status (VALID) at peer0:7051
=== Check commit readiness ===
{
        "approvals": {
                "org1MSP": true,
                "org2MSP": true
        }
}
[05:34:13] Committing chaincode definition...
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".
job.batch "commit-chaincode" deleted
job.batch/commit-chaincode created
[05:34:16] Waiting for chaincode commit...
job.batch/commit-chaincode condition met
=== Setting up MSP ===
=== Committing chaincode with MAJORITY endorsement (both peers) ===
2025-11-25 13:34:19.779 UTC 0001 INFO [chaincodeCmd] ClientWait -> txid [a41258fbe12076d648ea3dfa5aba947f302fd580e994e833e51505a4b5af3325] committed with status (VALID) at peer0.org2-net:7051
2025-11-25 13:34:19.790 UTC 0002 INFO [chaincodeCmd] ClientWait -> txid [a41258fbe12076d648ea3dfa5aba947f302fd580e994e833e51505a4b5af3325] committed with status (VALID) at peer0.org1-net:7051
=== Query committed ===
Committed chaincode definition for chaincode 'sensorcc' on channel 'sensorchannel':
Version: 1.0, Sequence: 3, Endorsement Plugin: escc, Validation Plugin: vscc, Approvals: [org1MSP: true, org2MSP: true]
[05:34:24] Testing chaincode...
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".
job.batch "test-chaincode" deleted
job.batch/test-chaincode created
[05:34:38] Waiting for chaincode test...
Found 2 pods, using pod/test-chaincode-xzj5x
=== Setting up MSP ===
=== Testing chaincode invocation ===
Error: endorsement failure during invoke. response: status:500 message:"You've asked to invoke a function that does not exist: InitLedger" 
[05:34:59] Chaincode test completed
[05:34:59] Chaincode deployment completed!