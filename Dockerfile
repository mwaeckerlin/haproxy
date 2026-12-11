FROM mwaeckerlin/very-base AS init
RUN $PKG_INSTALL g++
COPY init.cpp .
RUN g++ -static -Os -flto=auto -fno-rtti -ffunction-sections -fdata-sections \
        -Wl,--gc-sections -Wl,-s -std=c++20 -Wall -Wextra -Werror -o init init.cpp
RUN strip -s -R .comment -R .gnu.version --strip-unneeded init

FROM mwaeckerlin/very-base AS build
RUN $PKG_INSTALL haproxy
COPY --from=init init /usr/bin/init
COPY --chmod=0644 conf/haproxy.cfg /etc/haproxy/haproxy.cfg

RUN tar cph \
        /usr/sbin/haproxy /usr/bin/init /etc/haproxy/haproxy.cfg \
        $(ldd /usr/sbin/haproxy | sed -n 's,.* => \([^ ]*\) .*,\1,p' | sort -u) \
    | tar xpC /root/

FROM mwaeckerlin/scratch
ENV CONTAINERNAME="haproxy"
USER ${RUN_USER}
HEALTHCHECK --interval=30s --timeout=5s --start-period=10s --retries=3 \
    CMD ["/usr/bin/init", "--healthcheck"]
ENTRYPOINT ["/usr/bin/init"]
COPY --from=build /root/ /
