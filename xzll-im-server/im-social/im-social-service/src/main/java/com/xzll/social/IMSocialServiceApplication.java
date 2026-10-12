package com.xzll.social;

import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.context.properties.ConfigurationPropertiesScan;
import org.springframework.cloud.client.discovery.EnableDiscoveryClient;
import org.springframework.cloud.openfeign.EnableFeignClients;
import org.springframework.scheduling.annotation.EnableScheduling;
import org.springframework.transaction.annotation.EnableTransactionManagement;

@SpringBootApplication(scanBasePackages = {"com.xzll"})
@EnableTransactionManagement
@ConfigurationPropertiesScan
@EnableDiscoveryClient
@EnableScheduling
@EnableFeignClients
public class IMSocialServiceApplication {
    public static void main(String[] args) {
        SpringApplication application = new SpringApplication(IMSocialServiceApplication.class);
        application.run(args);
    }
}
