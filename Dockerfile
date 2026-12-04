# Find eligible builder images on Docker Hub:
# https://hub.docker.com/r/hexpm/elixir/tags

ARG ELIXIR_VERSION=1.20.4
ARG OTP_VERSION=29.1
ARG ALPINE_VERSION=3.22.5

ARG BUILDER_IMAGE="hexpm/elixir:${ELIXIR_VERSION}-erlang-${OTP_VERSION}-alpine-${ALPINE_VERSION}"
ARG RUNNER_IMAGE="alpine:${ALPINE_VERSION}"

FROM ${BUILDER_IMAGE} AS build

# install build dependencies
RUN apk add --no-cache build-base git python3 nodejs npm

# prepare build dir
WORKDIR /app

# install hex + rebar
RUN mix local.hex --force && \
    mix local.rebar --force

# set build ENV
ENV MIX_ENV="prod"

# install mix dependencies
COPY mix.exs mix.lock ./
RUN mix deps.get --only $MIX_ENV
RUN mkdir config

# copy compile-time config files before we compile dependencies
# to ensure any relevant config change will trigger the dependencies
# to be re-compiled.
COPY config/config.exs config/prod.exs config/
RUN mix deps.compile

COPY priv priv

COPY lib lib

COPY assets assets
RUN npm ci --prefix assets

# compile assets
RUN mix assets.deploy

# Compile the release
RUN mix compile

# Changes to config/runtime.exs don't require recompiling the code
COPY config/config.exs config/prod.exs config/
COPY config/runtime.exs config/
COPY rel rel
RUN mix release

# Debug: show what mix release actually produced
RUN ls -la _build/prod/ && ls -la _build/prod/rel/ && ls _build/prod/rel/cozy_checkout/bin

# start a new build stage so that the final image will only contain
# the compiled release and other runtime necessities
FROM ${RUNNER_IMAGE} AS app

RUN apk add --no-cache libstdc++ openssl ncurses-libs chromium font-dejavu imagemagick

WORKDIR "/app"
RUN chown nobody /app

# Crashpad uses the XDG directories even when Chrome has a separate user-data-dir.
# The nobody account does not have a writable home in the Alpine image.
RUN mkdir -p /app/.chromium/config /app/.chromium/cache && \
    chown -R nobody:root /app/.chromium && \
    chmod -R 700 /app/.chromium

# Private outgoing mail spool; mount a persistent volume here in Coolify.
RUN mkdir -p /app/var/mail-spool && chown nobody:root /app/var/mail-spool && chmod 700 /app/var/mail-spool
ENV MAILBOX_ATTACHMENTS_SPOOL_DIR="/app/var/mail-spool"

# set runner ENV
ENV MIX_ENV="prod"
ENV CHROME_EXECUTABLE="/usr/bin/chromium"
ENV XDG_CONFIG_HOME="/app/.chromium/config"
ENV XDG_CACHE_HOME="/app/.chromium/cache"

# Only copy the final release from the build stage
COPY --from=build --chown=nobody:root /app/_build/prod/rel/cozy_checkout ./

USER nobody

# If using an environment that doesn't automatically reap zombie processes,
# consider adding an init process via tini:
# https://github.com/krallin/tini
# start.sh runs pending Ecto migrations, then boots the Phoenix server
CMD ["/app/bin/start.sh"]
