# vks-automation


Add Cluster to cluster when you add to ArgoCD.  This allows day 2 workflow
argocd cluster add vks-cluster01 \
  --label cert-manager=enabled \
  --label env=prod \
  --namespace argocd-shared

addon-cert-manager: enabled

addon-prometheus: enabled

addon-ingress: enabled