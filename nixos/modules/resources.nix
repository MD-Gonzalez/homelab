{ config, lib, pkgs, ... }:

{
  # inotify budget. Limits are per numeric uid and containers share the host
  # kernel's accounting, so every uid-1000 pod (Jellyfin, *arr stack, slskd,
  # Syncthing, Navidrome...) draws from one pool. The default 128 instances
  # was silently exhausted; Jellyfin and slskd crash-looped on the next
  # restart (2026-09-27).
  boot.kernel.sysctl = {
    "fs.inotify.max_user_instances" = 1024;
    "fs.inotify.max_user_watches" = 1048576;
  };

  # Memory pressure. With zero swap the kernel reclaims file-backed pages in
  # a loop instead of invoking the OOM killer; earlyoom acts on free-memory
  # percentage, before that livelock starts. zram gives the kernel somewhere
  # to page so a spike degrades instead of wedging the node.
  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };
  services.earlyoom = {
    enable = true;
    freeMemThreshold = 5;
    freeSwapThreshold = 10;
  };
}
