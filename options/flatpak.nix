_: {
  services.flatpak = {
    enable = true;
    uninstallUnused = true;
    update.auto = {
      enable = true;
      onCalendar = "Sun 04:10";
    };
    remotes = [
      {
        name = "flathub";
        location = "https://dl.flathub.org/repo/flathub.flatpakrepo";
      }
      {
        name = "flatpark";
        location = "https://dl.flatpark.org/flatpark.flatpakrepo";
      }
    ];
    packages = [
      # applications
      "com.github.tchx84.Flatseal"
      "org.mozilla.firefox"
      "com.google.Chrome"
      "com.heroicgameslauncher.hgl"
      "com.valvesoftware.Steam"
      "org.prismlauncher.PrismLauncher"
      "com.discordapp.Discord"
      "com.rustdesk.RustDesk"
      "io.edcd.EDMarketConnector"

      # runtime dependencies
      "com.github.Matoking.protontricks"
      "runtime/org.freedesktop.Platform.VulkanLayer.lsfgvk/x86_64/26.08"

      #{ flatpakref = "<uri>"; sha256="<hash>"; }
      #{ appId = "APP_ID"; origin = "flathub";  commit=<hash>; }
      #{ appId = "APP_ID"; origin = "flatpark"; }
    ];
    overrides = {
      global = {
        # Force Wayland by default
        # Context.sockets = [
        #   "wayland"
        #   "!x11"
        #   "!fallback-x11"
        # ];

        Environment = {
          XCURSOR_THEME = "breeze_cursors";
        };
      };
    };
  };
}
