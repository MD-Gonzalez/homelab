{ config, lib, pkgs, ... }:

{
  # k3s
  services.k3s = {
    enable = true;
    role = "server";
    extraFlags = toString [
      "--data-dir /var/lib/k8s"
      "--disable traefik"
      "--disable servicelb"
      "--write-kubeconfig-mode 644"
      # Evict pods before the node starves. Default memory.available<100Mi is
      # far too late on a 31G box with no swap (2026-09-26: thrash livelock,
      # node unresponsive for hours). eviction-hard replaces kubelet's whole
      # default map, so the disk thresholds are restated here.
      "--kubelet-arg=eviction-hard=memory.available<1Gi,nodefs.available<10%,nodefs.inodesFree<5%,imagefs.available<15%"
      "--kubelet-arg=system-reserved=memory=2Gi"
    ];
  };
}
