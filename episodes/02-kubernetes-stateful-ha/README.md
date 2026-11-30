# Episode 02 · Kubernetes Stateful HA

[العربية](README.ar.md) · [Watch the Stateful HA video](https://www.youtube.com/watch?v=wIGgnuDW5Cs) · [Episode index](../../README.md)

**Beginner · 20–30 minutes after setup.** The video uses PostgreSQL and RabbitMQ to ask what happens when a stateful workload moves. This lab strips that question down to one order marker and two mounts. You don't need to install a database or a message broker.

## Before you start

Use Bash, kubectl, and a disposable Kubernetes cluster with a working default StorageClass that provisions a writable filesystem volume (for example, a local Minikube cluster with its storage provisioner enabled). The cluster must be able to pull BusyBox. Run the commands from this episode directory, in the same terminal. Confirm the local context name before changing anything; do not target a production or shared cluster.

```bash
kubectl config get-contexts
ctx=minikube
ns=fbvideos-lab02
kubectl --context "$ctx" get nodes
kubectl --context "$ctx" get storageclass
```

Use your actual local context in `ctx`. Check for a default StorageClass. A `WaitForFirstConsumer` class can provision after its first Pod is scheduled, so don't wait for the claim before creating the StatefulSet.

## 1. Mount scratch space and persistent storage

```bash
kubectl --context "$ctx" create namespace "$ns"
```

Stop if namespace creation fails or it already exists. Once creation succeeds:

```bash
k() { kubectl --context "$ctx" -n "$ns" "$@"; }
k apply -f storage-lab.yaml
k rollout status statefulset/orders --timeout=180s
k get pod,pvc
k get pvc orders-data-orders-0
```

The [manifest](storage-lab.yaml) gives one Pod two paths. `/scratch` uses `emptyDir` and belongs to the Pod's lifetime. `/data` uses a **PersistentVolumeClaim (PVC)**, a storage request that binds to a **PersistentVolume (PV)**. The StatefulSet's claim template creates `orders-data-orders-0` for replica 0. Expect `orders-0` to become Ready and the claim to become **Bound**. [Kubernetes volumes](https://kubernetes.io/docs/concepts/storage/volumes/#emptydir) · [PersistentVolumes and claims](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) · [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/)

## 2. Write an order marker to both mounts

```bash
old_uid=$(k get pod orders-0 -o jsonpath='{.metadata.uid}')
printf 'Original Pod UID: %s\n' "$old_uid"
k exec orders-0 -- sh -ec 'printf "%s\n" ORDER-42 | tee /scratch/order.txt /data/order.txt >/dev/null; cat /scratch/order.txt /data/order.txt'
```

Expect `ORDER-42` twice. Stop here if either write failed or the original UID is empty. **Predict:** after replacing the Pod, which copy will still be there?

## 3. Replace the Pod and compare

```bash
k delete pod orders-0 --timeout=120s
```

If deletion succeeds, wait for the replacement:

```bash
new_uid=''
for attempt in {1..30}; do
  new_uid=$(k get pod orders-0 -o jsonpath='{.metadata.uid}' 2>/dev/null) || new_uid=''
  if [ -n "$new_uid" ] && [ "$new_uid" != "$old_uid" ]; then break; fi
  sleep 2
done
if [ -n "$old_uid" ] && [ -n "$new_uid" ] && [ "$new_uid" != "$old_uid" ]; then
  printf 'New Pod UID: %s\n' "$new_uid"
  k wait --for=condition=Ready pod/orders-0 --timeout=120s
else
  printf 'Replacement not confirmed; stop and check Pod events.\n' >&2
fi
```

Proceed only when the replacement's UID differs and the Pod is Ready. The stable name `orders-0` is reused; the UID identifies a different Pod. Now check the markers:

```bash
k exec orders-0 -- sh -ec 'test ! -e /scratch/order.txt; echo "emptyDir: marker gone"; test "$(cat /data/order.txt)" = ORDER-42; printf "PVC: "; cat /data/order.txt'
k get pvc orders-data-orders-0
```

Expected output:

```text
emptyDir: marker gone
PVC: ORDER-42
```

A container restart within the **same Pod** normally keeps its `emptyDir`; this experiment replaced the whole Pod. The replacement got a fresh `emptyDir` and mounted the same PVC. The experiment demonstrates storage persistence across Pod replacement, not zero downtime, node-loss survival, replication, or backup recovery.

## 4. Connect it to the video

- **ReadWriteOnce** means read-write from one node, not necessarily one Pod. **ReadWriteMany** can allow multiple nodes to mount the volume if the backend supports it; mounting does not coordinate concurrent writes to the same database files.
- **PostgreSQL:** a replicated setup generally gives each server its own data directory. Replication, promotion and preventing the old primary from continuing to accept writes are separate problems.
- **RabbitMQ:** quorum queues replicate their state across broker nodes. A mounted PVC does not substitute for a surviving quorum.
- **Challenge:** If the replacement Pod must move to another node, what changes with node-local storage versus a backend that can attach there? Think about topology and attach delays before assuming the same result.

## Troubleshoot and clean up

- **PVC stays Pending:** run `k describe pvc orders-data-orders-0` and `k describe pod orders-0`. Check the StorageClass, provisioner and scheduling events. A claim alone doesn't create working storage if no provisioner or suitable PV is available.
- **Pod fails to start:** check Pod events for image pull, mount, or permissions errors. If the PVC uses node-local storage, don't infer that it can follow a Pod to another node.
- **Cleanup:** delete only the namespace you created above. This removes the lab PVC and may delete its backing volume depending on the PV reclaim policy. Don't store real data in this lab.

```bash
kubectl --context "$ctx" delete namespace "$ns" --timeout=120s
```


[PostgreSQL replication and standby](https://www.postgresql.org/docs/current/warm-standby.html) · [RabbitMQ quorum queues](https://www.rabbitmq.com/docs/quorum-queues)

**Validation status:** End-to-end cluster run pending.
