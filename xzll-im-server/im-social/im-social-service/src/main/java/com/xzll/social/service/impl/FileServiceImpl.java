package com.xzll.social.service.impl;

import cn.hutool.core.util.IdUtil;
import com.xzll.social.service.FileService;
import io.minio.MinioClient;
import io.minio.PutObjectArgs;
import io.minio.RemoveObjectArgs;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.stereotype.Service;
import org.springframework.web.multipart.MultipartFile;

/**
 * @Author: hzz
 * @Date: 2026/3/28
 * @Description: 文件服务实现（MinIO）
 */
@Service
@Slf4j
public class FileServiceImpl implements FileService {

    @Value("${minio.endpoint}")
    private String endpoint;

    @Value("${minio.accessKey}")
    private String accessKey;

    @Value("${minio.secretKey}")
    private String secretKey;

    @Value("${minio.bucketName}")
    private String bucketName;

    @Resource
    private MinioClient minioClient;

    @Override
    public String uploadFile(MultipartFile file) {
        return uploadFile(file, "social");
    }

    @Override
    public String uploadFile(MultipartFile file, String folder) {
        log.info("上传文件到MinIO_folder: {}, fileName: {}, size: {}", folder, file.getOriginalFilename(), file.getSize());
        try {
            String originalFilename = file.getOriginalFilename();
            String extension = "";
            if (originalFilename != null && originalFilename.contains(".")) {
                extension = originalFilename.substring(originalFilename.lastIndexOf("."));
            }
            String objectName = folder + "/" + IdUtil.fastSimpleUUID() + extension;

            minioClient.putObject(
                    PutObjectArgs.builder()
                            .bucket(bucketName)
                            .object(objectName)
                            .stream(file.getInputStream(), file.getSize(), -1)
                            .contentType(file.getContentType())
                            .build()
            );

            String fileUrl = endpoint + "/" + bucketName + "/" + objectName;
            log.info("上传文件成功_fileUrl: {}", fileUrl);
            return fileUrl;
        } catch (Exception e) {
            log.error("上传文件到MinIO失败", e);
            return null;
        }
    }

    @Override
    public boolean deleteFile(String fileUrl) {
        log.info("删除文件_fileUrl: {}", fileUrl);
        try {
            String objectName = fileUrl.substring(fileUrl.indexOf(bucketName) + bucketName.length() + 1);
            minioClient.removeObject(
                    RemoveObjectArgs.builder()
                            .bucket(bucketName)
                            .object(objectName)
                            .build()
            );
            log.info("删除文件成功");
            return true;
        } catch (Exception e) {
            log.error("删除文件失败", e);
            return false;
        }
    }
}
