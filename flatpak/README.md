# Flatpak & Flathub Packaging for Lumis (`uk.encrustace.lumis`)

## Local Flatpak Build (Arch Linux)
1. Install `flatpak-builder` (and ensure the GNOME runtime/SDK is present):
   ```bash
   sudo pacman -S flatpak-builder
   flatpak install flathub org.gnome.Platform//51 org.gnome.Sdk//51
   ```
2. Build, validate, and install locally:
   ```bash
   chmod +x flatpak/build-flatpak.sh
   ./flatpak/build-flatpak.sh
   ```
3. Launch Lumis:
   ```bash
   flatpak run uk.encrustace.lumis
   ```

## Flathub Submission Checklist
Before opening a PR to `flathub/flathub`:
1. **Replace local `dir` source** in `flatpak/uk.encrustace.lumis.yml` with a tagged release tarball URL + `sha256` (Flathub builds offline with no network access during `build-commands`).
2. **Add `<screenshots>`** to `linux/data/uk.encrustace.lumis.metainfo.xml` pointing to hosted PNG screenshots (Rooms, Effects, Monitor Sync).
3. **Confirm `<url type="homepage">`** and `<project_license>` match your public repository and `LICENSE` file.
4. **Verify ownership** of `uk.encrustace.lumis` via Flathub's domain/GitHub verification.
5. **Run Flathub linter:**
   ```bash
   flatpak run --command=flatpak-builder-lint org.flatpak.Builder manifest flatpak/uk.encrustace.lumis.yml
   ```
