# Everything needed to build and test the Linux version on Ubuntu 24.04. For Debian 12, which
# Raspberry Pi OS is based on, add: --build-arg BASE=swift:6.4-bookworm
ARG BASE=swift:6.4-noble
FROM $BASE

RUN apt-get update && apt-get install -y --no-install-recommends \
      cmake curl ninja-build pkg-config \
      libasound2-dev libdbus-1-dev libdecor-0-dev libdrm-dev libegl-dev libgbm-dev libgl-dev libgles-dev \
      libudev-dev libwayland-dev libx11-dev libxcursor-dev libxext-dev libxfixes-dev libxi-dev \
      libxkbcommon-dev libxrandr-dev libxss-dev libxtst-dev wayland-protocols \
      libegl1 libgles2 libgl1-mesa-dri \
      fonts-noto-core python3-pil \
    && rm -rf /var/lib/apt/lists/*

# Ubuntu 24.04 has no SDL3 package. It is built as a static library, so it ends up inside our program.
ARG SDL=3.4.22
ARG SDL_SHA256=60311d7eb782ba4db8dcf29c01c25e04071973a464a31dd96016dcdbe3ec9427
RUN curl -fsSL --connect-timeout 15 --max-time 90 --retry 5 --retry-all-errors -o /tmp/sdl.tar.gz https://github.com/libsdl-org/SDL/releases/download/release-$SDL/SDL3-$SDL.tar.gz \
    && echo "$SDL_SHA256  /tmp/sdl.tar.gz" | sha256sum -c \
    && mkdir /tmp/sdl && tar -xzf /tmp/sdl.tar.gz -C /tmp/sdl --strip-components=1 \
    && cmake -S /tmp/sdl -B /tmp/sdl/build -G Ninja -DCMAKE_BUILD_TYPE=Release \
         -DSDL_SHARED=OFF -DSDL_STATIC=ON -DSDL_TESTS=OFF -DSDL_AUDIO=OFF -DSDL_CAMERA=OFF \
         -DSDL_JOYSTICK=OFF -DSDL_HAPTIC=OFF -DSDL_GPU=OFF -DSDL_RENDER=OFF \
    && cmake --build /tmp/sdl/build && cmake --install /tmp/sdl/build --prefix /usr/local \
    && rm -rf /tmp/sdl /tmp/sdl.tar.gz

# The fonts closest to the Mac's: medium weight Japanese for the rain, and one for typing.
RUN apt-get update && apt-get install -y --no-install-recommends fonts-noto-cjk-extra fonts-noto-mono \
    && rm -rf /var/lib/apt/lists/*
