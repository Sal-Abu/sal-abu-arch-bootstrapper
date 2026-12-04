-- ~/.config/hypr/config/nvidia.lua
-- NVIDIA settings for Hyprland. install.sh copies this file only on machines
-- whose only GPU is an NVIDIA card (Turing or newer, nvidia-open driver);
-- hyprland.lua loads it when it exists. On hybrid laptops it is left out, so
-- Hyprland keeps rendering on the integrated GPU.

hl.env("LIBVA_DRIVER_NAME", "nvidia")          -- hardware video decoding (libva-nvidia-driver)
hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")  -- OpenGL from the NVIDIA driver
hl.env("NVD_BACKEND", "direct")                -- libva-nvidia-driver backend
