{
  lib,
  pkgs,
  ...
}: let
  sshConfig = ''
    Host git.ezyrium.com
      User git
      ProxyCommand /usr/bin/cloudflared access ssh --hostname %h
  '';

  agyCleanupScript = pkgs.writeShellScript "ezy-agy-cleanup" ''
    set -euo pipefail
    AGY_BIN="$HOME/.local/bin/agy"

    if [ -d "$HOME/.gemini/antigravity-cli/conversations" ]; then
      echo "[cleanup] Pruning Antigravity CLI conversations (>30d) and compacting idle DBs..."
      "$AGY_BIN" conversations clean --older-than 30d --yes || true
      "$AGY_BIN" conversations compact --yes || true
      "$AGY_BIN" conversations compact --delete-backups --yes || true
    fi

    if [ -d "$HOME/.gemini/antigravity/conversations" ]; then
      echo "[cleanup] Pruning Antigravity 2.0 conversations (>30d) and compacting idle DBs..."
      TMP_AGY_HOME="$(mktemp -d)"
      trap 'rm -rf "$TMP_AGY_HOME"' EXIT
      mkdir -p "$TMP_AGY_HOME/.gemini"
      ln -s "$HOME/.gemini/antigravity" "$TMP_AGY_HOME/.gemini/antigravity-cli"
      HOME="$TMP_AGY_HOME" "$AGY_BIN" conversations clean --older-than 30d --yes || true
      HOME="$TMP_AGY_HOME" "$AGY_BIN" conversations compact --yes || true
      HOME="$TMP_AGY_HOME" "$AGY_BIN" conversations compact --delete-backups --yes || true
    fi
  '';

  userCleanupScript = pkgs.writeShellScript "ezy-user-cleanup" ''
    set -euo pipefail

    echo "[cleanup] Starting weekly user maintenance..."

    # 1. Antigravity CLI (agy) & Antigravity 2.0 conversations (> 30 days) + offline DB compaction
    if [ -x "$HOME/.local/bin/agy" ]; then
      ${pkgs.ezy-tools-dev}/bin/dev -c "${agyCleanupScript}" || true
    fi

    # 2. Rootless Docker unused images, stopped containers, networks, and build cache (> 30 days)
    DOCKER_SOCK="''${XDG_RUNTIME_DIR:-/run/user/$(${pkgs.coreutils}/bin/id -u)}/docker.sock"
    if [ -S "$DOCKER_SOCK" ]; then
      echo "[cleanup] Pruning unused rootless Docker resources (>30d)..."
      DOCKER_HOST="unix://$DOCKER_SOCK" ${pkgs.docker}/bin/docker system prune -af --filter "until=720h" || true
    fi

    # 3. Superseded Cypress versions (always keep highest installed version; delete older ones > 30 days)
    if [ -d "$HOME/.cache/Cypress" ]; then
      LATEST_CYPRESS="$(${pkgs.findutils}/bin/find "$HOME/.cache/Cypress" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' \
        | ${pkgs.gnugrep}/bin/grep -E '^[0-9]+\.' \
        | ${pkgs.coreutils}/bin/sort -V \
        | ${pkgs.coreutils}/bin/tail -n 1 || true)"
      if [ -n "$LATEST_CYPRESS" ]; then
        ${pkgs.findutils}/bin/find "$HOME/.cache/Cypress" -mindepth 1 -maxdepth 1 -type d -regex '.*/[0-9]+\..*' \
          ! -name "$LATEST_CYPRESS" -mtime +30 -exec ${pkgs.coreutils}/bin/rm -rf {} + || true
      fi
    fi

    # 4. Stale Cargo crate archives (> 60 days) & user Nix profile generations (> 14 days)
    if [ -d "$HOME/.cargo/registry/cache" ]; then
      echo "[cleanup] Pruning stale Cargo crate tarballs (>60d)..."
      ${pkgs.findutils}/bin/find "$HOME/.cargo/registry/cache" -type f -name '*.crate' -mtime +60 -delete || true
    fi

    echo "[cleanup] Running user-level Nix garbage collection (>14d)..."
    ${pkgs.nix}/bin/nix-collect-garbage --delete-older-than 14d || true

    echo "[cleanup] Weekly user maintenance completed."
  '';
in {
  home = {
    packages = [
      pkgs.ezy-tools
      pkgs.ezy-tools-dev
    ];

    # Generate SSH known_hosts file with strict permissions (600) to avoid "Bad owner or permissions"
    # error caused by symlinks.
    activation.writeKnownHosts = lib.hm.dag.entryAfter ["writeBoundary"] ''
      mkdir -p $HOME/.ssh
      chmod 700 $HOME/.ssh
      rm -f $HOME/.ssh/known_hosts
      cp -f /etc/ssh/ssh_known_hosts $HOME/.ssh/known_hosts
      chmod 600 $HOME/.ssh/known_hosts
    '';

    # Generate SSH config file with strict permissions (600) to avoid "Bad owner or permissions"
    # error caused by symlinks to the world-readable Nix store (owned by nobody/root).
    activation.writeSshConfig = lib.hm.dag.entryAfter ["writeBoundary"] ''
      mkdir -p $HOME/.ssh
      chmod 700 $HOME/.ssh
      rm -f $HOME/.ssh/config
      cat <<EOF > $HOME/.ssh/config
      ${sshConfig}
      EOF
      chmod 600 $HOME/.ssh/config
    '';
  };

  programs.bash = {
    enable = true;
    initExtra = ''
      export VISUAL="vi"
      export EDITOR="$VISUAL"

      # ~/.local/bin
      export PATH="$PATH:''${HOME}/.local/bin"

      # prompt
      if [ -z "$name" ]; then
          PS1="\[\e[93m\]┌───(\u@\h) \[\e[37m\]\w\n\[\e[93m\]└─§> \[\e[0m\]"
      else
          PS1="\[\e[92m\]┌───(\u@''${name}) \[\e[37m\]\w\n\[\e[92m\]└─§> \[\e[0m\]"
      fi
    '';
  };

  programs.git = {
    enable = true;
    lfs.enable = true;
    settings = {
      user.name = "Ezyrath";
      user.email = "9325242+Ezyrath@users.noreply.github.com";
      init.defaultBranch = "main";
    };
    signing.signByDefault = true;
    signing.key = "E0DFB748B8F1E946";
  };

  # create config (libvirt/qemu)
  xdg.configFile."libvirt/qemu.conf" = {
    text = ''
      # Adapted from /var/lib/libvirt/qemu.conf
      # Note that AAVMF and OVMF are for Aarch64 and x86 respectively
      nvram = [ "/run/libvirt/nix-ovmf/AAVMF_CODE.fd:/run/libvirt/nix-ovmf/AAVMF_VARS.fd", "/run/libvirt/nix-ovmf/OVMF_CODE.fd:/run/libvirt/nix-ovmf/OVMF_VARS.fd" ]
    '';
  };

  # create config (pipewire) - create virtual microphone/speakers
  xdg.configFile."pipewire/pipewire.conf.d/91-virtual-cable.conf" = {
    text = ''
      context.objects = [
        { factory = adapter
          args = {
            factory.name     = support.null-audio-sink
            node.name        = "virtual-source"
            node.description = "Virtual Source"
            media.class      = "Audio/Source/Virtual"
            audio.position   = "FL,FR"
          }
        }
        { factory = adapter
          args = {
            factory.name     = support.null-audio-sink
            node.name        = "virtual-sink"
            node.description = "Virtual Sink"
            media.class      = "Audio/Sink"
            audio.position   = "FL,FR"
          }
        }
        { factory = adapter
          args = {
            factory.name     = support.null-audio-sink
            node.name        = "virtual-source-to-speakers"
            node.description = "Virtual Source connected to Speakers (Hidden)"
            media.class      = "Audio/Source/Virtual"
            audio.position   = "FL,FR"
          }
        }
      ]
    '';
  };

  # Automated user-space cache expiration and weekly maintenance timer
  systemd.user = {
    tmpfiles.rules = [
      "e %h/.local/share/Trash/files - - - 30d"
      "e %h/.local/share/Trash/info - - - 30d"
      "e %h/.cache/thumbnails - - - 30d"
      "e %h/.cache/nix - - - 30d"
      "e %h/.cache/drkonqi - - - 14d"
    ];

    services.ezy-user-cleanup = {
      Unit.Description = "Weekly cleanup of Antigravity chats, rootless Docker, and dev caches";
      Service = {
        Type = "oneshot";
        ExecStart = "${userCleanupScript}";
      };
    };

    timers.ezy-user-cleanup = {
      Unit.Description = "Weekly user cache and Antigravity conversation cleanup";
      Timer = {
        OnCalendar = "Sun 04:20";
        Persistent = true;
        RandomizedDelaySec = "5m";
      };
      Install.WantedBy = ["timers.target"];
    };
  };
}
