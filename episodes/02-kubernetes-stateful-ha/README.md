# Episode 02: Kubernetes Stateful HA

[العربي](README.ar.md) · [Watch Mahmoud Magdy's video](https://www.youtube.com/watch?v=wIGgnuDW5Cs) · [Episode index](../../README.md)

**45–60 minutes after cluster setup.** Configure storage, prove what a PVC retains, then recover a real RabbitMQ message and a committed PostgreSQL row after replacing their Pods. Each base exercise uses a single replica. The final drills describe what to test on a separate multi-node HA setup.

## 0. Configure storage and verify the cluster

Run from this episode directory in Bash (Git Bash on Windows is fine). Use a disposable local cluster and a working `kubectl`. The images are Linux containers. Do not use a production or shared cluster.

**Already have a local cluster?** Use the commands below and replace `minikube` with your actual local context. Expect Ready nodes and a writable filesystem StorageClass marked `(default)` which supports `ReadWriteOnce` (RWO). The manifests omit `storageClassName` to use that default. `get csidrivers` may be empty on a local cluster with a non-CSI provisioner; the writable PVC test below is the proof.

```bash
kubectl config get-contexts
ctx=minikube
ns=wtr-ep02
kubectl --context "$ctx" get nodes -o wide
kubectl --context "$ctx" get storageclass
kubectl --context "$ctx" get csidrivers
```

**Need a local storage setup?** With [Minikube](https://minikube.sigs.k8s.io/docs/start/) and a supported driver installed, create this disposable profile. It uses storage local to the Minikube node; it does not emulate cross-node disk attachment. On a cluster with a supported CSI driver, use the class supplied by your infrastructure and verify its provisioner, topology, volume binding mode and reclaim policy. To select a non-default class, add `storageClassName: YOUR_CLASS` under `volumeClaimTemplates[].spec` in each manifest **before** applying it.

```bash
minikube -p wtr-ep02 start
minikube -p wtr-ep02 addons enable storage-provisioner
minikube -p wtr-ep02 addons enable default-storageclass
ctx=wtr-ep02
kubectl --context "$ctx" get storageclass
```

**Create a fresh namespace.** If it already exists, stop and choose a different lab name. Use the same terminal throughout.

```bash
kubectl --context "$ctx" create namespace "$ns" && source ./lab-env.sh
```

| Exercise | Required Pod | Services | Volume and mount |
| --- | --- | --- | --- |
| Storage proof | `orders-0` (BusyBox) | `orders` (headless) | `orders-data-orders-0` at `/data`; `emptyDir` at `/scratch` |
| RabbitMQ | `rabbitmq-0` | `rabbitmq-headless`; `rabbitmq` (5672 AMQP, 15672 management) | `data-rabbitmq-0` at `/var/lib/rabbitmq` |
| PostgreSQL | `postgres-0` | `postgres-headless`; `postgres` (5432 SQL) | `data-postgres-0` at `/var/lib/postgresql/data` |

Each StatefulSet makes its own claim from a template. The headless Service governs its stable Pod identity; the ClusterIP Service is the client entry point. Clients run through the RabbitMQ UI or `psql` bundled in the Postgres container, so no client Pods are required. The storage provisioner may run separately from these workloads.

### Prove that storage actually works

```bash
k apply -f storage-lab.yaml &&
k rollout status statefulset/orders --timeout=240s &&
k get pod orders-0 -o wide &&
k get pvc orders-data-orders-0 -o wide
```

Expect `orders-0` Ready and its PVC Bound. If the class uses `WaitForFirstConsumer`, a claim can stay Pending until its Pod is scheduled. Inspect the bound PV and class:

```bash
pv=$(k get pvc orders-data-orders-0 -o jsonpath='{.spec.volumeName}')
kubectl --context "$ctx" get pv "$pv" -o wide
kubectl --context "$ctx" get storageclass -o wide
```

Write the same marker to both paths. Replace the Pod, confirm its new UID and verify the result:

```bash
k exec orders-0 -- sh -ec 'echo ORDER-42 | tee /scratch/order.txt /data/order.txt' &&
replace_lab_pod orders-0 &&
k exec orders-0 -- sh -ec 'test ! -e /scratch/order.txt; test "$(cat /data/order.txt)" = ORDER-42; cat /data/order.txt'
```

Expect `ORDER-42` once after replacement. `emptyDir` is tied to the Pod; the replacement mounts the same PVC. Stop and troubleshoot if this doesn't pass.

## 1. RabbitMQ: recover a persistent message

### Deploy and open the management UI

```bash
k create secret generic rabbitmq-lab-auth --from-literal=password=ep02-rmq-demo &&
k apply -f rabbitmq.yaml &&
k rollout status statefulset/rabbitmq --timeout=300s &&
k get pod rabbitmq-0 -o wide &&
k get pvc data-rabbitmq-0 -o wide
```

Expect `rabbitmq-0` Ready and `data-rabbitmq-0` Bound. Note the PVC's **VOLUME** column. The broker name is deliberately fixed to `rabbit@rabbitmq-0` in this single-node lab; RabbitMQ uses node identity when finding its data. Do not scale this manifest. The password is disposable and the UI is only forwarded to loopback.

In a **second Bash terminal** in this directory, set the same `ctx` and `ns`, source `./lab-env.sh`, and leave this running:

```bash
k port-forward --address 127.0.0.1 svc/rabbitmq 15672:15672
```

Open [http://127.0.0.1:15672](http://127.0.0.1:15672) and sign in as `lab` / `ep02-rmq-demo`.

### Publish and verify

1. Open **Queues and Streams → Add a new queue**. Use vhost `/`, name `orders.lab02`, type **Classic**, durability **Durable**, and leave auto-delete off.
2. Open `orders.lab02` and expand **Publish message**. Set delivery mode to **2 (Persistent)** using the delivery-mode field or the `delivery_mode` property. Enter payload `ORDER-42`, then publish. Do not consume it yet.
3. In the first terminal, verify that the queue is `classic`, durable `true`, with `messages_ready` equal to `1`. Only publish once; if you repeat the publish, the count increases.

```bash
k exec rabbitmq-0 -- rabbitmqctl list_queues -p / name type durable messages_ready
```

### Replace the broker Pod

```bash
replace_lab_pod rabbitmq-0 &&
k get pvc data-rabbitmq-0 -o wide &&
k exec rabbitmq-0 -- rabbitmqctl list_queues -p / name type durable messages_ready
```

Expect a new Pod UID, the same PV, and one ready message again. The port-forward may end when the original Pod is deleted; restart it in terminal two if needed. In **Get messages**, use **Ack message requeue true** and fetch one message. Confirm the payload is `ORDER-42`. Acknowledge without requeue only if you want to consume it. The single broker is unavailable during replacement; this is a persistence test.

## 2. PostgreSQL: recover a committed order

```bash
k create secret generic postgres-lab-auth --from-literal=password=ep02-pg-demo &&
k apply -f postgres.yaml &&
k rollout status statefulset/postgres --timeout=300s &&
k get pod postgres-0 -o wide &&
k get pvc data-postgres-0 -o wide
```

Expect `postgres-0` Ready and `data-postgres-0` Bound. Note the PV. Postgres 17 stores its database in the explicit `PGDATA` subdirectory of the mounted volume. This avoids initializing in a mount root that might already contain filesystem entries. The readiness probe uses TCP so it does not mark the temporary local initialization server Ready.

Apply [seed-orders.sql](seed-orders.sql) through the client Service; the script commits order 42. Query it before replacement:

```bash
k exec -i postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -v ON_ERROR_STOP=1' < seed-orders.sql
```

```bash
k exec postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -Atc "SELECT id, status FROM lab_orders WHERE id = 42"'
```

Expect `42|confirmed`. Now replace the Pod:

```bash
replace_lab_pod postgres-0 &&
k get pvc data-postgres-0 -o wide
```

Run the same query **without** rerunning the seed script:

```bash
k exec postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -Atc "SELECT id, status FROM lab_orders WHERE id = 42"'
```

Expect a new UID, the same PV and `42|confirmed`. The client Service remains, but a single primary cannot accept queries while its only Pod is unavailable. The Secret is for first initialization; changing the Kubernetes Secret later does not change the password already stored in the database.

## 3. From recovery to HA: two separate drills

Run these extensions only on a separate disposable multi-node cluster with storage that matches the failure you want to simulate. They are different deployments from the manifests above.

1. **RabbitMQ quorum drill.** Use the [RabbitMQ Cluster Operator](https://www.rabbitmq.com/kubernetes/operator/using-operator) to deploy three broker Pods, each with its own PVC, spread across nodes. Declare a **quorum** queue after all three brokers join. Use [quorum status](https://www.rabbitmq.com/docs/quorum-queues) to verify three members and identify its leader. Publish with publisher confirms and consume through the client Service. Remove the leader Pod and record reconnect time; with two healthy members, the queue should recover. Check whether a confirmed test message is still consumable. Losing two members before they recover means no majority; separate broker nodes alone do not guarantee quorum.
2. **PostgreSQL primary failover drill.** Use a separate [CloudNativePG cluster](https://cloudnative-pg.io/documentation/current/quickstart/) with `instances: 3`, one PVC per instance and Pods spread across nodes. Connect through its `-rw` Service. Verify standbys are streaming, commit a marker on the primary, then simulate primary loss in the disposable cluster. Check that a different Pod is promoted and the write Service points to it. Record write interruption (**RTO**) and which commits survived (**RPO**); asynchronous replication can lose recent commits, so don't infer zero data loss from one successful test. Before testing a partition, understand how the operator prevents two writable primaries.

**Storage failure cases:** RWO means writable by one **node**, not necessarily one Pod. RWX permits multiple nodes to mount when the driver supports it; it doesn't make shared PostgreSQL data directories safe. A local PV may strand the Pod if its node is down. A zonal disk may be attachable only within its zone, and even a compatible destination may wait for the old attachment to clear. Test failover separately from backup restoration.

## 4. Troubleshoot and clean up

```bash
k get pods,svc,pvc -o wide
k describe pod rabbitmq-0
k describe pvc data-rabbitmq-0
k logs postgres-0 --tail=100
k get events --sort-by=.lastTimestamp
```

- **Pending claim:** check the StorageClass, consumer Pod events and available nodes. For node or zone mismatches, inspect PV node affinity. For `Multi-Attach`, check the old node and volume attachment; do not force-delete a live writer.
- **CrashLoop or permissions error:** inspect logs, image-pull events, Secret name and mount path. Use a lab-supported driver; don't weaken permissions across the cluster to get a demo running.
- **No client connection:** check readiness and Service endpoints with `k get endpointslice`. For RabbitMQ, check the local port-forward. If port 15672 is busy locally, use `15673:15672` and open port 15673 instead.
- **Protect other work:** stop the port-forward with Ctrl+C. Delete only your lab namespace. This deletes lab PVCs; the PV's reclaim policy determines whether the backing storage is deleted or retained.

```bash
kubectl --context "$ctx" delete namespace "$ns" --timeout=180s
```

[StorageClasses](https://kubernetes.io/docs/concepts/storage/storage-classes/) · [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/) · [Persistent volumes and access modes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) · [RabbitMQ image](https://github.com/docker-library/docs/tree/master/rabbitmq) · [PostgreSQL image](https://github.com/docker-library/docs/tree/master/postgres) · [PostgreSQL standby and replication](https://www.postgresql.org/docs/17/warm-standby.html)

**Validation:** End-to-end cluster execution pending.
