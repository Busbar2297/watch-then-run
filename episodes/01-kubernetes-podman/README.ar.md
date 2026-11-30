# الحلقة 01 · Kubernetes وPodman

[English](README.md) · [فيديو Docker vs. Podman](https://www.youtube.com/watch?v=hbJu300F_u0) · [فهرس الحلقات](../../README.ar.md)

**محمود مجدي · مبتدئ · حوالي 25 دقيقة بعد التجهيز**

هنكمّل على مثال Nginx من فيديو *Docker vs. Podman*. هنشغّل نفس الـImage في اللاب مرتين: الأول بـPodman، وبعدين على Kubernetes. أهم تجربة: وقّف الـContainer أو امسح الـPod وشوف مين بيرجّع الـApp، وإمتى.

# قبل ما تبدأ

- استخدم Bash على Linux أو على بيئة فيها الأدوات دي شغّالة: `podman` و`kubectl` و`curl`. على Windows أو macOS، شغّل [Podman machine](https://docs.podman.io/en/latest/markdown/podman-machine.1.html) لو بتستخدم Podman من الـhost.

- استخدم **Local Kubernetes cluster للتجربة بس**. لو معندكش، ابدأ من [Minikube setup](https://minikube.sigs.k8s.io/docs/start/). تثبيت الأدوات وتنزيل الـImages مش داخلين في الـ25 دقيقة. Podman وKubernetes بيحتاجوا وصول للـRegistry.

- الـImage قالب للتشغيل. الـContainer نسخة شغالة منه. الـPod أصغر وحدة Kubernetes بيشغّلها، وممكن تحتوي على Container أو أكتر. الـDeployment بيطلب عدد معين من الـPods، وبيستخدم ReplicaSet للمحافظة على العدد.

# 1 شغّل Container على جهازك

```bash
podman info
podman run -d --name fbv01-nginx -p 127.0.0.1:8080:80 docker.io/library/nginx:alpine
podman ps --filter name=fbv01-nginx
curl -fsS http://127.0.0.1:8080/ | grep -F 'Welcome to nginx'
```

**المفروض تشوف:** Container شغّال وصفحة Nginx. الـ8080 على جهازك بيتحوّل للـ80 جوّه الـContainer. لو الـ8080 مشغول، اختار 8082 في الأمر وفي عنوان curl.

اتوقع إيه اللي هيحصل بعد السطر الأول هنا، وبعدين جرّب:

```bash
podman stop fbv01-nginx
podman ps -a --filter name=fbv01-nginx
curl -fsS --max-time 3 http://127.0.0.1:8080/
```

**المفروض تشوف:** الـContainer اتوقف والطلب فشل. في التشغيل ده مفيش Controller مطلوب منه يفضل محافظ على نسخة شغّالة. Podman يقدر يدعم restart policies أو يشتغل مع systemd، بس ده مختلف عن Kubernetes Deployment. [مرجع Podman run](https://docs.podman.io/en/latest/markdown/podman-run.1.html)

# 2 شغّل نفس التطبيق على Kubernetes

اتأكد من اسم الـContext المحلي من القائمة. غيّر قيمة `ctx` لو اسم الـLocal cluster عندك مختلف. **متكملش** لو الـContext مش خاص باللاب، أو لو الـNamespace موجود من تجربة سابقة.

```bash
kubectl config get-contexts
ctx=minikube
kubectl --context "$ctx" get nodes
kubectl --context "$ctx" create namespace fbvideos-lab01
```

استخدم ملف [deployment.yaml](deployment.yaml) من فولدر الحلقة. الـSelector فيه مطابق للـLabels على الـPod template، والملف فيه الـDeployment والـService.

```bash
kubectl --context "$ctx" -n fbvideos-lab01 apply -f deployment.yaml
kubectl --context "$ctx" -n fbvideos-lab01 rollout status deployment/lab-web --timeout=120s
kubectl --context "$ctx" -n fbvideos-lab01 get deployment,replicaset,pod,service
kubectl --context "$ctx" -n fbvideos-lab01 port-forward svc/lab-web 8081:80
```

افتح Terminal تاني وشغّل `curl -fsS http://127.0.0.1:8081/ | grep -F 'Welcome to nginx'`. المفروض تشوف نفس الصفحة. الـService بيدي التطبيق عنوان ثابت **جوه الـCluster**، والـport-forward هو اللي وصّلك له من جهازك. لو قفلت الـport-forward بـCtrl+C، الـApp نفسه لسه شغّال. [مرجع Services](https://kubernetes.io/docs/concepts/services-networking/service/) · [مرجع port-forward](https://kubernetes.io/docs/reference/kubectl/generated/kubectl_port-forward/)

# 3 امسح Pod وشوف مين هيعوّضه

اقفل الـport-forward بـCtrl+C وارجع لنفس الـTerminal اللي فيه `ctx`. هات اسم الـPod الوحيد العامل بالـLabel:

```bash
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web
```

امسحه بالأمر ده بعد ما تستبدل `POD_NAME` بالاسم اللي ظهر:

```bash
kubectl --context "$ctx" -n fbvideos-lab01 delete pod POD_NAME
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web -w
```

**المفروض تشوف:** Pod جديد باسم مختلف يوصل لـ`1/1 Running`. الـReplicaSet شاف إن العدد الفعلي أقل من العدد المطلوب فرجّعه لواحد. ده بيورّيك recovery، مش zero downtime ولا HA؛ مع نسخة واحدة ممكن يحصل انقطاع. اقفل الـwatch بـCtrl+C، وأعد أمر الـport-forward لو عايز تتأكد إن الصفحة رجعت. [مرجع Deployments](https://kubernetes.io/docs/concepts/workloads/controllers/deployment/)

# تحدي صغير

غيّر `replicas: 1` في الملف إلى `replicas: 2`، وأعد `apply`، وبعدها راقب الـPods:

```bash
kubectl --context "$ctx" -n fbvideos-lab01 get pods -l app=lab-web -w
```

لما الاتنين يبقوا جاهزين، كرر حذف **Pod واحد**. هل التاني فضل شغّال أثناء التعويض؟ حتى لو فضل شغّال، الـLocal cluster مش دليل إنك تقدر تتحمّل سقوط Node أو إن الـApp بقى HA.

**سؤال قبل ما تقفل:** لو مكتوب `replicas: 2` ومسحت Pod، ليه العدد بيرجع لاثنين؟ ولو غيّرت العدد المطلوب لواحد في الـDeployment، ليه المرة دي الـController مش هيعوّض النسخة اللي اتشالت؟

# لو خطوة وقفت

- **`ImagePullBackOff`:** استخدم `kubectl --context "$ctx" -n fbvideos-lab01 describe pod POD_NAME` واقرأ الـEvents. اتأكد إن الـNode يقدر يوصل للـRegistry وإن اسم الـImage صح. الـImage اللي نزلتها في Podman مش بالضرورة موجودة عند Kubernetes.

- **الـPort مشغول:** غيّر الجزء الشمال في `8081:80` إلى بورت محلي فاضي، واستعمل نفس الرقم في curl.

# التنظيف

اقفل الـport-forward والـwatch لو شغّالين. امسح **بس** الموارد اللي أنشأتها مخصوص للاب:

```bash
podman rm fbv01-nginx
kubectl --context "$ctx" delete namespace fbvideos-lab01
```

**الفكرة اللي تاخدها معاك:** نفس الـImage؛ فرق كبير بين إنك تشغّل Container بنفسك وإنك تطلب من Kubernetes يحافظ على عدد معين من الـPods. في اللاب ده Podman وKubernetes بيشغّلوا التطبيق بشكل مستقل. Podman مش مطلوب عشان Kubernetes يشغّل الـImage.

**حالة الاختبار:** الخطوات والـManifest اتراجعوا. لسه محتاجين تشغيل اللاب بالكامل على Cluster محلي.
