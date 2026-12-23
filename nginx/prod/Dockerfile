FROM nginx:1.27-alpine

RUN apk add --no-cache certbot gettext openssl

COPY default.conf.template /etc/nginx/templates/default.conf.template
COPY entrypoint.sh /usr/local/bin/personal-site-entrypoint.sh
RUN chmod 0755 /usr/local/bin/personal-site-entrypoint.sh

ENTRYPOINT ["/usr/local/bin/personal-site-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
