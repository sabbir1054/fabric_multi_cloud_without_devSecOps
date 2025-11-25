
┌──(sabbir㉿kali)-[~/PROJECTS/thesis/multicloud_without_devSecOps]
└─$ ./scripts/deploy-fabric.sh status

╔══════════════════════════════════════════════════════════════╗
║   Hyperledger Fabric Multi-Cloud Deployment (Helm-based)     ║
║                                                              ║
║   Cluster 1: Orderer + Org1 (asia-south1-a)                  ║
║   Cluster 2: Org2 (asia-south1-b)                            ║
╚══════════════════════════════════════════════════════════════╝


══════════════════════════════════════════════════════════════
  Deployment Status
══════════════════════════════════════════════════════════════


=== Cluster 1 (Orderer + Org1) ===
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".

Namespace: ordererorg-net
NAME                            READY   STATUS      RESTARTS   AGE
fabric-orderernode-orderer1-0   2/2     Running     0          3h39m
osnadmin-channel-join-tw7l5     0/1     Completed   0          3h35m

Namespace: org1-net
NAME                       READY   STATUS      RESTARTS   AGE
approve-chaincode-2gxkf    0/1     Completed   0          13m
check-readiness-qvkrv      0/1     Completed   0          9m34s
commit-chaincode-z5472     0/1     Completed   0          5m28s
fabric-peernode-peer0-0    3/3     Running     0          3h39m
install-chaincode-26wtr    0/1     Completed   0          21m
peer0-join-channel-lc9rm   0/1     Completed   0          3h28m
test-chaincode-45cv8       0/1     Completed   0          4m37s
verify-cc-92mv4            0/1     Error       0          15m

=== Cluster 2 (Org2) ===
Switched to context "gke_sabbir-thesis_asia-south1-b_cloud2-org2".

Namespace: org2-net
NAME                        READY   STATUS      RESTARTS   AGE
approve-chaincode-qhx79     0/1     Completed   0          12m
approve-org2-retry2-6867x   0/1     Completed   0          73m
fabric-peernode-peer0-0     3/3     Running     0          3h39m
install-chaincode-q24s4     0/1     Completed   0          20m
peer0-join-channel-fx9rw    0/1     Completed   0          3h27m

=== External Services ===
Switched to context "gke_sabbir-thesis_asia-south1-a_cloud1-org1".
Orderer:
orderer1   LoadBalancer   34.118.232.43   35.200.196.220   7050:32208/TCP,7443:31696/TCP,9443:32565/TCP,7055:31634/TCP   6h35m   app=orderer1
Org1 Peer:
peer0   LoadBalancer   34.118.228.124   34.180.8.25   7051:32449/TCP,7053:32455/TCP,5984:32447/TCP,7443:31612/TCP,9443:31888/TCP   5h30m   app=peer0
Switched to context "gke_sabbir-thesis_asia-south1-b_cloud2-org2".
Org2 Peer:
peer0   LoadBalancer   34.118.229.29   34.93.227.48   7051:30767/TCP,7053:31877/TCP,5984:30671/TCP,7443:30189/TCP,9443:30210/TCP   5h29m   app=peer0