FROM node:20-slim

WORKDIR /app

COPY package.json package-lock.json* ./
RUN npm install --omit=dev

COPY index.js app-check.js ./

ENV PORT=8080

CMD ["npm", "start"]
