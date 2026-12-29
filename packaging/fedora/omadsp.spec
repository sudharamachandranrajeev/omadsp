# This input is an already-built, locally verified payload.
%global debug_package %{nil}
%global _build_id_links none
%global __os_install_post %{nil}
%global __provides_exclude_from ^/usr/lib/omadsp/.*$
%global __requires_exclude ^libflutter_linux_gtk[.]so.*$
Name:           omadsp
Version:        %{bundle_version}
Release:        1
Summary:        PipeWire equalizer and desktop controller
License:        LicenseRef-Unspecified
Source0:        omadsp-%{version}-payload.tar
ExclusiveArch:  x86_64
Requires:       pipewire >= 1.6.6
Requires:       pipewire-module-filter-chain-lv2
Requires:       wireplumber >= 0.5
Requires:       lsp-plugins-lv2
Requires:       gtk3

%description
Local audio processing with a command line client, Flutter desktop controls,
an optional systemd user service and an optional Omarchy widget.

%install
mkdir -p "%{buildroot}"
tar -xf "%{SOURCE0}" -C "%{buildroot}"

%files
%defattr(-,root,root,-)
/usr/bin/omadsp
/usr/bin/omadspd
/usr/bin/omadsp-desktop
/usr/lib/omadsp
/usr/lib/systemd/user/omadspd.service
/usr/share/applications/*.desktop
/usr/share/omadsp
%if 0%{?has_ladspa}
/usr/lib/ladspa/*.so
%endif
