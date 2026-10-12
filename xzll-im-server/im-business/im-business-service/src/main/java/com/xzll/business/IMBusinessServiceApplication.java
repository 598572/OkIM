package com.xzll.business;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;
import org.springframework.cloud.client.discovery.EnableDiscoveryClient;
import org.springframework.transaction.annotation.EnableTransactionManagement;

@SpringBootApplication(scanBasePackages  = {"com.xzll"})
// ch08批B4审查(P1-2)：DataSyncCompensationTask 的 @Scheduled 依赖此注解（此前缺失，补偿任务不会运行）
@org.springframework.scheduling.annotation.EnableScheduling
@EnableTransactionManagement
@ConfigurationPropertiesScan
@EnableDiscoveryClient
public class IMBusinessServiceApplication {

    public static void main(String[] args) {
        SpringApplication application = new SpringApplication(IMBusinessServiceApplication.class);
        application.run(args);
    }

}
