{ config, lib, pkgs, ... }:

# Tap-to-update for the k3s workloads.
#   diun  --POST-->  /hooks/diun   --> ntfy notification with an "Update now" button
#   phone --POST-->  /hooks/update --> pull new image into containerd, rollout restart
# Pods run with imagePullPolicy: IfNotPresent, so only this path ever changes
# what version runs; a plain restart (power cut, reschedule) reuses the cache.

let
  ntfy      = "http://10.43.109.119";      # ntfy Service ClusterIP (same as diun uses)
  topic     = "homelab-updates";
  self      = "http://10.0.0.50:9000";
  tokenFile = "/var/lib/updater/token";     # created by hand, never in git

  runtime = with pkgs; [ config.services.k3s.package curl jq coreutils gnused ];

  notify = pkgs.writeShellApplication {
    name = "updater-notify";
    runtimeInputs = runtime;
    text = ''
      payload=$1
      image=$(jq -r .image <<<"$payload")
      status=$(jq -r .status <<<"$payload")
      if [ -z "$image" ] || [ "$image" = null ]; then echo "unparseable payload: $payload" >&2; exit 1; fi
      digest=$(jq -r '.digest // ""' <<<"$payload" | cut -c1-19)
      token=$(cat ${tokenFile})
      short=''${image#docker.io/}; short=''${short#library/}
      url="${self}/hooks/update?image=$(jq -rn --arg i "$image" '$i|@uri')"
      jq -n --arg topic "${topic}" --arg title "Update available: $short" \
            --arg msg "$image ($status $digest)" --arg url "$url" --arg token "$token" \
        '{topic:$topic, title:$title, message:$msg, tags:["package"],
          actions:[{action:"http", label:"Update now", url:$url, method:"POST",
                    headers:{"X-Token":$token}, clear:true}]}' \
        | curl -fsS -H 'Content-Type: application/json' -d @- "${ntfy}/" >/dev/null
    '';
  };

  run = pkgs.writeShellApplication {
    name = "updater-run";
    runtimeInputs = runtime;
    text = ''
      image=$1
      say() { curl -fsS -H "Title: $1" -H "Tags: $3" -d "$2" "${ntfy}/${topic}" >/dev/null || true; }
      norm() { local i=$1
        case $i in
          */*) [[ ''${i%%/*} == *.* ]] || i="docker.io/$i" ;;
          *)   i="docker.io/library/$i" ;;
        esac; echo "$i"; }
      pull() { { k3s ctr -n k8s.io images pull "$image" >/dev/null; } 2>&1; }
      if ! err=$(pull); then
        sleep 15
        if ! err=$(pull); then
          logger -t updater "pull failed for $image: $err"
          say "Update FAILED: pull" "$image — $(tail -c 250 <<<"$err")" "x"; exit 1
        fi
      fi
      mapfile -t deps < <(k3s kubectl get deploy -A -o jsonpath='{range .items[*]}{.metadata.namespace} {.metadata.name} {.spec.template.spec.containers[*].image}{"\n"}{end}' \
        | while read -r ns name imgs; do for im in $imgs; do
            [ "$(norm "$im")" = "$image" ] && echo "$ns $name"; done; done)
      if [ ''${#deps[@]} -eq 0 ]; then say "Update: nothing to do" "$image is not used by any deployment" "grey_question"; exit 0; fi
      for d in "''${deps[@]}"; do ns=''${d% *}; name=''${d#* }
        k3s kubectl -n "$ns" rollout restart "deploy/$name" >/dev/null
        if k3s kubectl -n "$ns" rollout status "deploy/$name" --timeout=5m >/dev/null 2>&1; then
          say "Updated: $name" "$image" "white_check_mark"
        else
          say "Update FAILED: $name" "$image — rollout did not complete; kubectl -n $ns describe deploy/$name" "x"
        fi
      done
    '';
  };

  apply = pkgs.writeShellApplication {
    name = "updater-apply";
    runtimeInputs = runtime ++ [ pkgs.systemd ];
    text = ''
      image=$1; token=$2
      if [ -z "$token" ] || [ "$token" != "$(cat ${tokenFile})" ]; then echo "forbidden"; exit 1; fi
      systemd-run --quiet --unit "updater-$(date +%s)" ${run}/bin/updater-run "$image"
      echo "update of $image started"
    '';
  };

  hooks = pkgs.writeText "updater-hooks.json" (builtins.toJSON [
    { id = "diun";
      "execute-command" = "${notify}/bin/updater-notify";
      "pass-arguments-to-command" = [ { source = "entire-payload"; } ];
      "incoming-payload-content-type" = "application/json";
      "response-message" = "ok"; }
    { id = "update";
      "execute-command" = "${apply}/bin/updater-apply";
      "pass-arguments-to-command" = [ { source = "url"; name = "image"; } { source = "header"; name = "X-Token"; } ];
      "include-command-output-in-response" = true; }
  ]);
in {
  systemd.services.updater = {
    description = "tap-to-update webhook for k3s workloads";
    wantedBy = [ "multi-user.target" ];
    after = [ "network-online.target" "k3s.service" ];
    wants = [ "network-online.target" ];
    serviceConfig = {
      ExecStart = "${pkgs.webhook}/bin/webhook -hooks ${hooks} -ip 10.0.0.50 -port 9000";
      Restart = "on-failure";
    };
  };
}
