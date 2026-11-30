# الحلقة 02 · Stateful HA على Kubernetes

[English](README.md) · [اتفرّج على الفيديو](https://www.youtube.com/watch?v=wIGgnuDW5Cs) · [فهرس الحلقات](../../README.ar.md)

**مبتدئ · 20–30 دقيقة بعد التجهيز.** في الفيديو بنتكلم عن PostgreSQL وRabbitMQ: لما الـPod يتبدّل، إيه اللي بيحصل للداتا؟ هنصغّر المسألة من غير Database ولا Broker. هنكتب علامة طلب واحدة، `ORDER-42`، في مكانين جوّه نفس الـPod ونشوف إيه اللي هيفضل بعد ما يتبدّل.

## قبل ما تبدأ

هتحتاج Bash وkubectl وKubernetes cluster محلي ومخصص للتجربة، فيه Default StorageClass شغّال بيعمل writable filesystem volumes، زي Minikube مع تفعيل الـStorage Provisioner. الـCluster لازم يقدر ينزّل BusyBox. شغّل الأوامر من فولدر الحلقة وفي نفس الـTerminal. متستخدمش Production أو Cluster مشترك.

```bash
kubectl config get-contexts
ctx=minikube
ns=fbvideos-lab02
kubectl --context "$ctx" get nodes
kubectl --context "$ctx" get storageclass
```

حط اسم الـContext المحلي الصحيح في `ctx`. اتأكد إن فيه Default StorageClass. لو مكتوب `WaitForFirstConsumer`، ممكن الـVolume يتعمل بعد ما الـPod يتحدد له Node، فمتستناش الـPVC قبل إنشاء الـStatefulSet.

## 1 جهّز مكان مؤقت ومكان للتخزين

```bash
kubectl --context "$ctx" create namespace "$ns"
```

لو إنشاء الـNamespace فشل أو الاسم موجود من قبل، قف هنا. بعد نجاح الإنشاء:

```bash
k() { kubectl --context "$ctx" -n "$ns" "$@"; }
k apply -f storage-lab.yaml
k rollout status statefulset/orders --timeout=180s
k get pod,pvc
k get pvc orders-data-orders-0
```

الـ[Manifest](storage-lab.yaml) عامل مكانين: `/scratch` راكب على `emptyDir` وعمره مرتبط بالـPod. و`/data` راكب على **PVC**، يعني طلب Storage بيرتبط بـ**PV**، اللي هو مورد التخزين. الـStatefulSet بيعمل Claim اسمه `orders-data-orders-0` للنسخة رقم صفر. المتوقع إن `orders-0` يبقى Ready والـPVC يبقى **Bound**. [Volumes](https://kubernetes.io/docs/concepts/storage/volumes/#emptydir) · [PV وPVC](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) · [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/)

## 2 اكتب رقم الطلب في المكانين

```bash
old_uid=$(k get pod orders-0 -o jsonpath='{.metadata.uid}')
printf 'Original Pod UID: %s\n' "$old_uid"
k exec orders-0 -- sh -ec 'printf "%s\n" ORDER-42 | tee /scratch/order.txt /data/order.txt >/dev/null; cat /scratch/order.txt /data/order.txt'
```

المفروض `ORDER-42` يظهر مرتين. متكملش لو الكتابة فشلت أو الـUID الأول طلع فاضي. **اتوقع قبل ما تجرّب:** أنهي نسخة هتفضل لما الـPod يتبدّل؟

## 3 امسح الـPod وقارن النتيجة

```bash
k delete pod orders-0 --timeout=120s
```

لو الحذف نجح، استنى الـPod البديل:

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

متكملش غير لما الـUID الجديد يختلف والـPod يبقى Ready. الاسم `orders-0` رجع زي ما هو، لكن الـUID اتغيّر، يعني ده Pod تاني. دلوقتي اقرأ العلامتين:

```bash
k exec orders-0 -- sh -ec 'test ! -e /scratch/order.txt; echo "emptyDir: marker gone"; test "$(cat /data/order.txt)" = ORDER-42; printf "PVC: "; cat /data/order.txt'
k get pvc orders-data-orders-0
```

المفروض تشوف:

```text
emptyDir: marker gone
PVC: ORDER-42
```

لو الـContainer عمل Restart جوّه **نفس الـPod**، الـ`emptyDir` عادةً بيفضل. هنا الـPod كله اتبدّل، فبدأ بـ`emptyDir` فاضي وركب نفس الـPVC. ده بيثبت إن العلامة فضلت بعد تبديل الـPod في التجربة، مش إن الخدمة اشتغلت من غير انقطاع أو إن الداتا هتفضل لو الـNode وقع.

## 4 اربط التجربة بالفيديو

- **ReadWriteOnce** معناه إن الـVolume يتفتح read-write من Node واحد، مش بالضرورة Pod واحد. **ReadWriteMany** ممكن يسمح بأكتر من Node لو الـStorage بيدعم ده، بس مش بينظّم الكتابة المتزامنة على نفس ملفات قاعدة البيانات.
- **PostgreSQL:** في التصميم المعتاد للـReplication، كل Server له Data Directory خاص بيه. الـReplication واختيار الـPrimary الجديد ومنع القديم من استكمال الكتابة مسائل منفصلة عن الـPVC.
- **RabbitMQ:** الـQuorum Queue بتعمل Replication لحالتها بين Broker Nodes. وجود PVC مش بديل عن وجود Quorum شغّال.
- **تحدي:** لو الـPod اضطر يروح Node تاني، إيه الفرق لو التخزين Node-local أو لو الـBackend يقدر يركّب نفس الـVolume هناك؟ فكر في مكان التخزين والوقت اللي الـAttach ممكن ياخده.

## لو خطوة وقفت والتنظيف

- لو الـPVC واقف على **Pending**، شغّل `k describe pvc orders-data-orders-0` و`k describe pod orders-0` وشوف الـEvents. راجع الـStorageClass والـProvisioner والـScheduling.
- لو الـPod مش بيبدأ، دور في الـEvents على مشاكل الـImage Pull أو الـMount أو الصلاحيات.
- امسح **بس** الـNamespace اللي أنشأته للاب. ده هيمسح الـPVC، وممكن يمسح الـVolume نفسه حسب الـReclaim Policy. متحطّش داتا حقيقية في اللاب.

```bash
kubectl --context "$ctx" delete namespace "$ns" --timeout=120s
```


[PostgreSQL replication and standby](https://www.postgresql.org/docs/current/warm-standby.html) · [RabbitMQ quorum queues](https://www.rabbitmq.com/docs/quorum-queues)

**حالة الاختبار:** لسه محتاجين نشغّل اللاب بالكامل على Cluster للتجربة.
