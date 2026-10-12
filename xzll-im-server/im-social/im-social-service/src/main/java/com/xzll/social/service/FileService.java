package com.xzll.social.service;

import org.springframework.web.multipart.MultipartFile;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 文件服务接口
 */
public interface FileService {

    /**
     * 上传文件到MinIO
     *
     * @param file 文件
     * @return 文件访问URL
     */
    String uploadFile(MultipartFile file);

    /**
     * 上传文件到MinIO指定目录
     *
     * @param file   文件
     * @param folder 目录
     * @return 文件访问URL
     */
    String uploadFile(MultipartFile file, String folder);

    /**
     * 删除文件
     *
     * @param fileUrl 文件URL
     * @return 是否成功
     */
    boolean deleteFile(String fileUrl);
}
