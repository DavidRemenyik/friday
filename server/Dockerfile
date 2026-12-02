FROM oven/bun:1.4.4
WORKDIR /app
COPY package.json bun.lock ./
RUN bun install --frozen-lockfile --production --ignore-scripts
COPY index.ts push.ts preview.ts quota.ts signin.ts email.ts cloud.ts provider.ts Doto-latin.woff2 Doto-OFL.txt ./
USER bun
ENV NODE_ENV=production
EXPOSE 8080
CMD ["bun", "index.ts"]
