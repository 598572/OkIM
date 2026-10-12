# business 的  Dockerfile 内容
# jdk镜像
FROM eclipse-temurin:21-jdk
# 挂载
VOLUME /tmp
COPY im-business-service.jar im-business-service.jar
COPY start.sh /start.sh
RUN chmod +x /start.sh
# 启动命令 - 先等 Nacos 就绪再启动应用
ENTRYPOINT ["/start.sh"]
# 暴露端口 与服务端口保持一致
EXPOSE 8083