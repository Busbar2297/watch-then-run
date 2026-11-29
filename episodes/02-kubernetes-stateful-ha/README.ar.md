# الحلقة 02: Kubernetes Stateful HA

[English](README.md) · [فيديو محمود مجدي](https://www.youtube.com/watch?v=wIGgnuDW5Cs) · [فهرس الحلقات](../../README.ar.md)

**45–60 دقيقة بعد تجهيز الـ cluster.** هنبدأ بتظبيط الـ storage ونتأكد إنه بيحفظ البيانات. بعد كده هنرجّع رسالة من RabbitMQ وصفّ متسجّل في PostgreSQL بعد ما نبدّل الـ Pod. في التجربتين الأساسيتين هنشغّل replica واحدة. وفي الآخر هتلاقي تجربتين إضافيتين لاختبار HA على cluster منفصل.

## 0. جهّز الـ storage واتأكد من الـ cluster

شغّل الأوامر من فولدر الحلقة في Bash، أو Git Bash لو على Windows. استخدم Kubernetes cluster محلي للتجارب و`kubectl` شغّال. الـ images هنا Linux. ما تستخدمش production أو cluster مشترك.

**عندك cluster محلي؟** غيّر `minikube` لاسم الـ context بتاعك. اتأكد إن الـ nodes حالتها Ready وفيه StorageClass عليها `(default)` بتدعم filesystem قابلة للكتابة و`ReadWriteOnce`. الـ manifests بتستخدم الـ default class. لو `get csidrivers` مرجّعتش حاجة على cluster محلي، ده ممكن يكون طبيعي لو الـ provisioner مش CSI. الاختبار العملي تحت هو اللي هيثبت إن الـ PVC شغّالة.

```bash
kubectl config get-contexts
ctx=minikube
ns=wtr-ep02
kubectl --context "$ctx" get nodes -o wide
kubectl --context "$ctx" get storageclass
kubectl --context "$ctx" get csidrivers
```

**محتاج تجهّز الـ storage محليًا؟** لو عندك [Minikube](https://minikube.sigs.k8s.io/docs/start/) وdriver مناسب، اعمل profile خاص بالتجربة وفعّل الـ addons دي. الـ storage هنا على نفس الـ node، فده مش اختبار لنقل الـ volume بين nodes. لو عندك CSI driver، استخدم الـ StorageClass المناسبة للبنية عندك وراجع الـ provisioner والـ topology والـ binding mode والـ reclaim policy. لو عايز class غير الـ default، ضيف `storageClassName: YOUR_CLASS` تحت `volumeClaimTemplates[].spec` في كل manifest قبل ما تعمل apply.

```bash
minikube -p wtr-ep02 start
minikube -p wtr-ep02 addons enable storage-provisioner
minikube -p wtr-ep02 addons enable default-storageclass
ctx=wtr-ep02
kubectl --context "$ctx" get storageclass
```

**اعمل namespace جديدة.** لو الاسم موجود، قف واختار اسم تاني للتجربة. كمّل في نفس الـ terminal.

```bash
kubectl --context "$ctx" create namespace "$ns" && source ./lab-env.sh
```

| التجربة | الـ Pod المطلوب | الـ Services | الـ Volume ومكان الـ mount |
| --- | --- | --- | --- |
| اختبار الـ storage | `orders-0` (BusyBox) | `orders` (headless) | `orders-data-orders-0` على `/data`؛ و`emptyDir` على `/scratch` |
| RabbitMQ | `rabbitmq-0` | `rabbitmq-headless`؛ و`rabbitmq` (5672 AMQP و15672 للإدارة) | `data-rabbitmq-0` على `/var/lib/rabbitmq` |
| PostgreSQL | `postgres-0` | `postgres-headless`؛ و`postgres` (5432 SQL) | `data-postgres-0` على `/var/lib/postgresql/data` |

كل StatefulSet بتعمل claim من الـ template بتاعتها. الـ headless Service جزء من هوية الـ Pod الثابتة، والـ ClusterIP Service نقطة دخول الـ clients. هتستخدم واجهة RabbitMQ و`psql` الموجود جوّه PostgreSQL، فمش محتاج client Pod إضافية. الـ storage provisioner ممكن يكون شغّال بشكل منفصل عن الـ workloads دي.

### اثبت إن الـ storage شغّالة

```bash
k apply -f storage-lab.yaml &&
k rollout status statefulset/orders --timeout=240s &&
k get pod orders-0 -o wide &&
k get pvc orders-data-orders-0 -o wide
```

المفروض `orders-0` تبقى Ready والـ PVC تبقى Bound. لو الـ class بتستخدم `WaitForFirstConsumer`، ممكن الـ claim تفضل Pending لحد ما الـ Pod تتجدول. شوف الـ PV اللي اتربطت والـ class بتاعتها:

```bash
pv=$(k get pvc orders-data-orders-0 -o jsonpath='{.spec.volumeName}')
kubectl --context "$ctx" get pv "$pv" -o wide
kubectl --context "$ctx" get storageclass -o wide
```

اكتب نفس القيمة في المكانين. بدّل الـ Pod واتأكد إن الـ UID اتغيّر:

```bash
k exec orders-0 -- sh -ec 'echo ORDER-42 | tee /scratch/order.txt /data/order.txt' &&
replace_lab_pod orders-0 &&
k exec orders-0 -- sh -ec 'test ! -e /scratch/order.txt; test "$(cat /data/order.txt)" = ORDER-42; cat /data/order.txt'
```

بعد التبديل المفروض تشوف `ORDER-42` مرة واحدة. الـ `emptyDir` مرتبطة بعُمر الـ Pod، لكن الـ Pod الجديدة ركّبت نفس الـ PVC. لو الاختبار فشل، حل مشكلة الـ storage قبل ما تكمل.

## 1. RabbitMQ: رجّع رسالة Persistent

### شغّل الـ broker وافتح واجهة الإدارة

```bash
k create secret generic rabbitmq-lab-auth --from-literal=password=ep02-rmq-demo &&
k apply -f rabbitmq.yaml &&
k rollout status statefulset/rabbitmq --timeout=300s &&
k get pod rabbitmq-0 -o wide &&
k get pvc data-rabbitmq-0 -o wide
```

المفروض `rabbitmq-0` تبقى Ready و`data-rabbitmq-0` تبقى Bound. سجّل قيمة **VOLUME**. اسم الـ broker ثابت في التجربة دي: `rabbit@rabbitmq-0`. RabbitMQ بيعتمد على الهوية دي عشان يوصل للبيانات بتاعته. ما تزودش الـ replicas في الـ manifest دي. الـ password للتجربة بس والواجهة متاحة على جهازك عن طريق loopback.

في **Bash terminal تانية** من نفس الفولدر، عرّف نفس `ctx` و`ns`، وشغّل `source ./lab-env.sh`، وسيب الأمر ده شغّال:

```bash
k port-forward --address 127.0.0.1 svc/rabbitmq 15672:15672
```

افتح [http://127.0.0.1:15672](http://127.0.0.1:15672) وسجّل دخول بـ `lab` / `ep02-rmq-demo`.

### ابعت رسالة واتأكد إنها موجودة

1. افتح **Queues and Streams → Add a new queue**. اختار vhost `/`، واسم `orders.lab02`، ونوع **Classic**، و**Durable**، وسيب auto-delete مقفول.
2. افتح `orders.lab02` وبعدها **Publish message**. اختار **2 (Persistent)** من delivery mode أو حط `delivery_mode` بقيمة `2` في الـ properties. اكتب `ORDER-42` في الـ payload واعمل publish. ما تستهلكش الرسالة دلوقتي.
3. ارجع للـ terminal الأولى. المفروض الـ queue تبقى `classic` و`durable = true`، و`messages_ready = 1`. ابعت مرة واحدة عشان العداد ما يزيدش.

```bash
k exec rabbitmq-0 -- rabbitmqctl list_queues -p / name type durable messages_ready
```

### بدّل الـ broker Pod

```bash
replace_lab_pod rabbitmq-0 &&
k get pvc data-rabbitmq-0 -o wide &&
k exec rabbitmq-0 -- rabbitmqctl list_queues -p / name type durable messages_ready
```

المفروض الـ UID يتغيّر، والـ PV تفضل نفسها، والرسالة ترجع جاهزة. لو الـ port-forward وقف بعد حذف الـ Pod، شغّله تاني. في **Get messages** اختار **Ack message requeue true** واقرأ رسالة واحدة من غير ما تشيلها من الـ queue. اتأكد إن الـ payload هو `ORDER-42`. لو اخترت ack من غير requeue بتستهلك الرسالة. طول فترة التبديل ما فيش broker تاني يخدم الطلبات، فده اختبار persistence.

## 2. PostgreSQL: رجّع order بعد الـ commit

```bash
k create secret generic postgres-lab-auth --from-literal=password=ep02-pg-demo &&
k apply -f postgres.yaml &&
k rollout status statefulset/postgres --timeout=300s &&
k get pod postgres-0 -o wide &&
k get pvc data-postgres-0 -o wide
```

المفروض `postgres-0` تبقى Ready و`data-postgres-0` تبقى Bound. سجّل الـ PV. في Postgres 17 حددنا `PGDATA` كفولدر جوّه الـ mount، عشان التهيئة ما تحصلش في فولدر ممكن يكون فيه ملفات من الـ filesystem. الـ readiness probe بتتأكد من TCP عشان ما تعتبرش السيرفر المؤقت بتاع التهيئة Ready.

شغّل [seed-orders.sql](seed-orders.sql) عن طريق الـ client Service. ده بيعمل commit للـ order رقم 42. اقرأ الصف قبل التبديل:

```bash
k exec -i postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -v ON_ERROR_STOP=1' < seed-orders.sql
```

```bash
k exec postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -Atc "SELECT id, status FROM lab_orders WHERE id = 42"'
```

المفروض النتيجة `42|confirmed`. بدّل الـ Pod:

```bash
replace_lab_pod postgres-0 &&
k get pvc data-postgres-0 -o wide
```

شغّل نفس الـ query **من غير ما تعيد الـ seed**:

```bash
k exec postgres-0 -- sh -ec 'PGPASSWORD="$POSTGRES_PASSWORD" psql -h postgres -U lab -d orders -Atc "SELECT id, status FROM lab_orders WHERE id = 42"'
```

المفروض تشوف UID جديد، ونفس الـ PV، ونفس النتيجة `42|confirmed`. الـ Service نفسها بتفضل موجودة، لكن مفيش primary تانية تستقبل الـ queries وقت التبديل. الـ Secret للتهيئة الأولى؛ تعديلها بعد كده مش بيغيّر تلقائيًا الـ password المتخزّن جوّه الـ database.

## 3. من استرجاع البيانات لاختبار HA

جرّب السيناريوهات دي على multi-node cluster منفصل للتجارب، وبـ storage مناسبة للعطل اللي هتحاكيه. الـ manifests اللي فوق للـ single replica، مش للتجربتين دول.

1. **RabbitMQ quorum.** استخدم [RabbitMQ Cluster Operator](https://www.rabbitmq.com/kubernetes/operator/using-operator) لتشغيل 3 broker Pods، كل واحد بـ PVC مستقلة، ومتوزعين على nodes مختلفة. بعد ما التلاتة ينضموا، اعمل **quorum queue** وتأكد من التلات أعضاء والـ leader باستخدام [quorum status](https://www.rabbitmq.com/docs/quorum-queues). ابعت رسالة بـ publisher confirm. احذف الـ leader Pod وقِس وقت الـ reconnect، واتأكد إنك لسه تقدر تستهلك الرسالة. مع عضوين سليمين، متوقع الـ queue ترجع تشتغل. لو فقدت عضوين قبل التعافي، مفيش majority.
2. **PostgreSQL primary failover.** استخدم [CloudNativePG](https://cloudnative-pg.io/documentation/current/quickstart/) على cluster منفصل بـ `instances: 3` وPVC مستقلة لكل instance، ووزّع الـ Pods على nodes مختلفة. اتصل بالـ `-rw` Service، واتأكد إن الـ standbys بتعمل streaming. اعمل commit لقيمة تجريبية وبعدين حاكي فقدان الـ primary. اتأكد إن Pod تانية اترقّت وإن الـ Service بقت تشير ليها. قِس فترة توقف الكتابة (**RTO**) وشوف آخر commits رجعت (**RPO**). مع asynchronous replication ممكن تفقد آخر commits. قبل تجربة network partition، افهم إزاي الـ operator بيمنع وجود primary اتنين بيقبلوا كتابة.

**حالات storage لازم تفصلها عن HA:** مع RWO أكتر من Pod على نفس الـ node ممكن يقدروا يركّبوا نفس الـ volume. RWX ممكن يسمح بالـ mount من أكتر من node، لكنه مش ضمان إنهم يكتبوا بأمان في نفس ملفات PostgreSQL. الـ local PV ممكن تفضل مرتبطة بـ node واقعة. والـ zonal disk ممكن تركب جوّه نفس الـ zone بس، وتتأخر لحد ما الـ attachment القديم يتشال. واختبار استرجاع backup تجربة مختلفة عن failover.

## 4. حل المشاكل والتنضيف

```bash
k get pods,svc,pvc -o wide
k describe pod rabbitmq-0
k describe pvc data-rabbitmq-0
k logs postgres-0 --tail=100
k get events --sort-by=.lastTimestamp
```

- **الـ PVC Pending:** راجع StorageClass والـ provisioner والـ events. لو المشكلة node أو zone، راجع PV node affinity. لو ظهر `Multi-Attach`، راجع الـ node والـ attachment القديم. ما تعملش force delete لـ writer لسه شغّال.
- **CrashLoop أو permission denied:** شوف الـ logs والـ events، واتأكد من الـ image والـ Secret والـ mount path. استخدم driver مناسب للاب بدل ما تقلّل صلاحيات الحماية على مستوى الـ cluster.
- **مش قادر تتصل:** شوف الـ readiness والـ Service endpoints بـ `k get endpointslice`. في RabbitMQ راجع الـ port-forward، ولو 15672 مستخدم عندك جرب `15673:15672` وافتح port 15673.
- **التنضيف:** اقفل الـ port-forward بـ Ctrl+C وامسح الـ namespace اللي عملتها للاب بس. ده بيمسح الـ PVCs؛ الـ reclaim policy هي اللي بتحدد مصير الـ storage نفسها.

```bash
kubectl --context "$ctx" delete namespace "$ns" --timeout=180s
```

[StorageClasses](https://kubernetes.io/docs/concepts/storage/storage-classes/) · [StatefulSets](https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/) · [Persistent volumes وaccess modes](https://kubernetes.io/docs/concepts/storage/persistent-volumes/) · [RabbitMQ image](https://github.com/docker-library/docs/tree/master/rabbitmq) · [PostgreSQL image](https://github.com/docker-library/docs/tree/master/postgres) · [PostgreSQL replication](https://www.postgresql.org/docs/17/warm-standby.html)

**الاختبار:** التشغيل الكامل على cluster لسه ما اتعملش.
