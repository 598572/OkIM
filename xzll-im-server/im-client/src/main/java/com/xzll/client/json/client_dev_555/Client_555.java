package com.xzll.client.json.client_dev_555;



import com.xzll.client.json.client111.WebsocketClient111;

import java.net.URISyntaxException;

/**
 * @Author: hzz
 * @Date: 2022/1/14 10:29:25
 * @Description:
 */
public class Client_555 {

    private static final String huawei="127.0.0.1";
    private static final String XUNIJI="127.0.0.1";
    private static final String XUNIJI_家="127.0.0.1";
    public static final String LOCAL = "127.0.0.1";
    public static final String GONGWANG = "127.0.0.1";

    public static void start(String[] args) {
//        WebsocketClient555 websocketClient111 = new WebsocketClient555(huawei, 80);
        WebsocketClient111 websocketClient111 = new WebsocketClient111(LOCAL, 10001);
        try {
            websocketClient111.run();
        } catch (InterruptedException e) {
            e.printStackTrace();
        } catch (URISyntaxException e) {
            e.printStackTrace();
        }
    }

    public static void main(String[] args) {
        start(new String[0]);
    }

}
