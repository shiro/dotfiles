{
  stdenv,
  llvmPackages,
  libbpf,
  linuxHeaders,
  pkg-config,
}:

stdenv.mkDerivation {
  name = "touchpad-palm";
  src = ./.;
  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libbpf ];
  buildPhase = ''
    ${llvmPackages.clang-unwrapped}/bin/clang -target bpf -D__TARGET_ARCH_x86 -O2 -g -Wall -Werror \
      -I${libbpf}/include -I${linuxHeaders}/include -c palm.bpf.c -o palm.bpf.o
    $CC -O2 -Wall -Werror load.c -o touchpad-palm $(pkg-config --cflags --libs libbpf)
  '';
  installPhase = ''
    install -Dm755 touchpad-palm $out/bin/touchpad-palm
    install -Dm644 palm.bpf.o $out/lib/palm.bpf.o
  '';
  # stripping breaks the BTF of the BPF object
  dontStrip = true;
}
