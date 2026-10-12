package com.xzll.business.controller;

import cn.hutool.json.JSONObject;
import cn.hutool.json.JSONUtil;
import com.xzll.business.config.MinioConfig;
import com.xzll.business.service.UserProfileService;
import com.xzll.common.constant.enums.FileBusinessType;
import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.common.pojo.dto.MsgContentDTO;
import com.xzll.common.pojo.request.UpdateUserProfileAO;
import com.xzll.common.pojo.response.UserProfileVO;
import io.minio.GetObjectArgs;
import io.minio.MinioClient;
import io.minio.PutObjectArgs;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.http.HttpHeaders;
import org.springframework.http.ResponseEntity;
import org.springframework.util.StreamUtils;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

import java.awt.Graphics2D;
import java.awt.image.BufferedImage;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.UUID;
import javax.imageio.ImageIO;

/**
 * 文件上传控制器
 * 处理头像等文件上传到MinIO
 */
@RestController
@RequestMapping("/api/file")
@Slf4j
public class FileUploadController extends BaseController {

    @Resource
    private MinioClient minioClient;

    @Resource
    private MinioConfig minioConfig;

    @Resource
    private UserProfileService userProfileService;

    // 文件上传配置
    @Value("${minio.file.upload.base-url:http://localhost:8080/im-business/api/file/}")
    private String fileBaseUrl;

    @Value("${minio.file.upload.avatar.max-size:5242880}")  // 5MB = 5 * 1024 * 1024
    private long avatarMaxSize;

    @Value("${minio.file.upload.chat.max-size:20971520}")   // 20MB = 20 * 1024 * 1024
    private long chatFileMaxSize;

    /**
     * 上传头像（安全版本，自动从Token获取当前用户ID）
     */
    @PostMapping("/uploadAvatar")
    public WebBaseResponse<FileUploadResult> uploadAvatar(
            @RequestParam("file") MultipartFile file) {

        try {
            // 1. 从上下文获取当前登录用户ID（安全校验）
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }
            
            log.info("用户{}上传头像，文件大小：{}", userId, file.getSize());

            // 2. 参数校验
            if (file.isEmpty()) {
                return WebBaseResponse.returnResultError("文件不能为空");
            }

            // 2. 文件类型校验
            String contentType = file.getContentType();
            log.info("文件上传调试 - 原始文件名: {}, ContentType: {}, 文件大小: {}", 
                file.getOriginalFilename(), contentType, file.getSize());
            
            if (!isImageFile(contentType)) {
                log.error("图片格式验证失败 - ContentType: {}, OriginalFilename: {}", 
                    contentType, file.getOriginalFilename());
                return WebBaseResponse.returnResultError("只支持图片格式文件");
            }

            // 3. 文件大小校验
            if (file.getSize() > avatarMaxSize) {
                return WebBaseResponse.returnResultError("文件大小不能超过" + (avatarMaxSize / 1024 / 1024) + "MB");
            }

            // 4. 生成文件名（按用户ID和业务类型划分）
            String originalFilename = file.getOriginalFilename();
            String fileExtension = getFileExtension(originalFilename);
            String cleanUserId = userId.replaceAll("[^a-zA-Z0-9]", "_"); // 替换特殊字符为下划线
            String fileName = generateFilePath(cleanUserId, FileBusinessType.AVATAR, fileExtension);

            // 5. 上传到MinIO
            minioClient.putObject(
                PutObjectArgs.builder()
                    .bucket(minioConfig.getBucketName())
                    .object(fileName)
                    .stream(file.getInputStream(), file.getSize(), -1)
                    .contentType(contentType)
                    .build()
            );

            // 6. 存储文件路径到数据库（不是完整URL，避免预签名URL过期问题）
            String storagePath = fileName;

            // 7. 更新用户头像路径到数据库（使用统一更新接口）
            UpdateUserProfileAO updateAO = new UpdateUserProfileAO();
            updateAO.setHeadImage(storagePath);
            UserProfileVO result = userProfileService.updateUserProfile(userId, updateAO);
            boolean updateSuccess = (result != null);

            // 8. 生成永久访问URL（短链接）
            String shortCode = generateShortCode(fileName);
            String avatarUrl = fileBaseUrl + "s/" + shortCode;
            log.info("URL生成调试 - fileBaseUrl: {}, shortCode: {}, 完整URL: {}", fileBaseUrl, shortCode, avatarUrl);
            if (!updateSuccess) {
                log.warn("头像上传成功但更新数据库失败，avatarUrl：{}", avatarUrl);
                // 注意：这里不回滚MinIO中的文件，因为后续可以重试更新数据库
            }

            log.info("用户{}头像上传成功：{}", userId, avatarUrl);
            return WebBaseResponse.returnResultSuccess("头像上传成功", new FileUploadResult(avatarUrl));

        } catch (Exception e) {
            log.error("头像上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    /**
     * 校验Base64解码后的文件路径安全性（防止路径遍历攻击）
     * @param filePath 解码后的文件路径
     * @return true-合法, false-非法
     */
    private boolean isValidFilePath(String filePath) {
        if (filePath == null || filePath.isEmpty()) {
            return false;
        }
        // 1. 路径不能包含路径遍历字符
        if (filePath.contains("..") || filePath.contains("\\")) {
            log.warn("路径遍历攻击嫌疑 - filePath包含..或反斜杠: {}", filePath);
            return false;
        }
        // 2. 路径必须以预期的bucket前缀开头（白名单）
        String[] allowedPrefixes = {"avatar/", "avatars/", "chat/", "images/", "voices/", "videos/", "files/", "thumbnails/"};
        boolean prefixValid = false;
        for (String prefix : allowedPrefixes) {
            if (filePath.startsWith(prefix) || filePath.contains("/" + prefix)) {
                prefixValid = true;
                break;
            }
        }
        if (!prefixValid) {
            log.warn("路径遍历攻击嫌疑 - filePath不以合法前缀开头: {}", filePath);
            return false;
        }
        return true;
    }

    /**
     * 短链接文件访问接口
     */
    @GetMapping("/s/{shortCode}")
    @CrossOrigin
    public ResponseEntity<byte[]> getFileByShortCode(@PathVariable String shortCode) {
        try {
            // 从短码解码文件路径
            String filePath = new String(java.util.Base64.getDecoder().decode(shortCode));
            log.info("短链接访问文件，短码：{}，文件路径：{}", shortCode, filePath);

            // 安全校验：防止路径遍历攻击
            if (!isValidFilePath(filePath)) {
                log.error("短链接路径校验失败 - 非法路径: {}", filePath);
                return ResponseEntity.badRequest().build();
            }

            return getFileContent(filePath);
        } catch (Exception e) {
            log.error("短链接访问失败，shortCode：{}", shortCode, e);
            return ResponseEntity.notFound().build();
        }
    }
    
    /**
     * 永久图片访问代理接口（兼容旧接口）
     */
    @GetMapping("/image/{encodedPath}")
    @CrossOrigin
    public ResponseEntity<byte[]> getImage(@PathVariable String encodedPath) {
        try {
            // 解码文件路径
            String filePath = new String(java.util.Base64.getDecoder().decode(encodedPath));
            log.info("访问图片，文件路径：{}", filePath);

            // 安全校验：防止路径遍历攻击
            if (!isValidFilePath(filePath)) {
                log.error("图片路径校验失败 - 非法路径: {}", filePath);
                return ResponseEntity.badRequest().build();
            }

            // 从MinIO获取文件流
            InputStream inputStream = minioClient.getObject(
                GetObjectArgs.builder()
                    .bucket(minioConfig.getBucketName())
                    .object(filePath)
                    .build()
            );

            // 读取文件内容
            byte[] imageBytes = StreamUtils.copyToByteArray(inputStream);
            inputStream.close();

            // 设置响应头
            HttpHeaders headers = new HttpHeaders();

            // 根据文件扩展名设置Content-Type
            String contentType = getContentTypeByExtension(filePath);
            headers.set("Content-Type", contentType);
            headers.set("Cache-Control", "public, max-age=86400"); // 缓存1天
            headers.set("ETag", "\"" + filePath.hashCode() + "\""); // 添加ETag便于缓存
            headers.set("Access-Control-Allow-Origin", "*"); // 允许跨域访问

            log.info("图片访问成功，文件路径：{}，大小：{} bytes", filePath, imageBytes.length);
            return ResponseEntity.ok()
                    .headers(headers)
                    .body(imageBytes);

        } catch (Exception e) {
            log.error("图片访问失败，encodedPath：{}", encodedPath, e);
            return ResponseEntity.notFound().build();
        }
    }

    /**
     * 根据文件扩展名获取Content-Type
     */
    private String getContentTypeByExtension(String filePath) {
        String extension = getFileExtension(filePath).toLowerCase();
        switch (extension) {
            // 图片
            case ".jpg":
            case ".jpeg":
                return "image/jpeg";
            case ".png":
                return "image/png";
            case ".gif":
                return "image/gif";
            case ".webp":
                return "image/webp";
            case ".bmp":
                return "image/bmp";
            case ".svg":
                return "image/svg+xml";
            case ".ico":
                return "image/x-icon";
            case ".heic":
            case ".heif":
                return "image/heic";
            // 音频
            case ".mp3":
                return "audio/mpeg";
            case ".aac":
                return "audio/aac";
            case ".ogg":
                return "audio/ogg";
            case ".wav":
                return "audio/wav";
            case ".amr":
                return "audio/amr";
            case ".m4a":
                return "audio/mp4";
            // 视频
            case ".mp4":
                return "video/mp4";
            case ".avi":
                return "video/x-msvideo";
            case ".mov":
                return "video/quicktime";
            case ".mkv":
                return "video/x-matroska";
            case ".flv":
                return "video/x-flv";
            case ".wmv":
                return "video/x-ms-wmv";
            case ".m4v":
                return "video/mp4";
            // 文档
            case ".pdf":
                return "application/pdf";
            case ".doc":
                return "application/msword";
            case ".docx":
                return "application/vnd.openxmlformats-officedocument.wordprocessingml.document";
            case ".xls":
                return "application/vnd.ms-excel";
            case ".xlsx":
                return "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet";
            case ".ppt":
                return "application/vnd.ms-powerpoint";
            case ".pptx":
                return "application/vnd.openxmlformats-officedocument.presentationml.presentation";
            case ".txt":
                return "text/plain";
            case ".zip":
                return "application/zip";
            case ".rar":
                return "application/x-rar-compressed";
            case ".7z":
                return "application/x-7z-compressed";
            default:
                return "application/octet-stream"; // 通用二进制流
        }
    }

    /**
     * 上传聊天文件（单聊/群聊通用，安全版本，自动从Token获取当前用户ID）
     * 返回简单的 URL 字符串，适用于客户端自行组装消息内容JSON
     */
    @PostMapping("/uploadChatFile")
    public WebBaseResponse<FileUploadResult> uploadChatFile(
            @RequestParam("file") MultipartFile file) {

        try {
            // 1. 从上下文获取当前登录用户ID（安全校验）
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) {
                return WebBaseResponse.returnResultError("用户未登录或token无效");
            }

            log.info("用户{}上传聊天文件，文件大小：{}", userId, file.getSize());

            // 2. 参数校验
            if (file.isEmpty()) {
                return WebBaseResponse.returnResultError("文件不能为空");
            }

            // 3. 文件大小校验
            if (file.getSize() > chatFileMaxSize) {
                return WebBaseResponse.returnResultError("文件大小不能超过" + (chatFileMaxSize / 1024 / 1024) + "MB");
            }

            // 4. 生成文件名（统一存储到chat目录）
            String originalFilename = file.getOriginalFilename();
            String fileExtension = getFileExtension(originalFilename);
            String cleanUserId = userId.replaceAll("[^a-zA-Z0-9]", "_");
            String fileName = generateChatFilePath(cleanUserId, fileExtension);

            // 5. 上传到MinIO
            minioClient.putObject(
                PutObjectArgs.builder()
                    .bucket(minioConfig.getBucketName())
                    .object(fileName)
                    .stream(file.getInputStream(), file.getSize(), -1)
                    .contentType(file.getContentType())
                    .build()
            );

            // 6. 生成永久访问URL（短链接）
            String shortCode = generateShortCode(fileName);
            String fileUrl = fileBaseUrl + "s/" + shortCode;
            log.info("聊天文件URL生成 - 完整URL: {}", fileUrl);

            log.info("用户{}聊天文件上传成功：{}", userId, fileUrl);
            return WebBaseResponse.returnResultSuccess("文件上传成功", new FileUploadResult(fileUrl));

        } catch (Exception e) {
            log.error("聊天文件上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    // =====================================================================
    // 以下为分类型上传接口，返回结构化消息内容JSON，客户端可直接作为 msgContent 发送
    // =====================================================================

    /**
     * 上传图片消息文件
     * 返回 ImageContent JSON，客户端以 format=4(IMAGE_MSG) 发送
     */
    @PostMapping("/uploadImage")
    public WebBaseResponse<MediaUploadResult> uploadImage(
            @RequestParam("file") MultipartFile file) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) return WebBaseResponse.returnResultError("用户未登录或token无效");
            if (file.isEmpty()) return WebBaseResponse.returnResultError("文件不能为空");
            if (file.getSize() > chatFileMaxSize) return WebBaseResponse.returnResultError(
                    "文件大小不能超过" + (chatFileMaxSize / 1024 / 1024) + "MB");

            String contentType = file.getContentType();
            if (!isImageFile(contentType)) {
                return WebBaseResponse.returnResultError("只支持图片格式（jpg/png/gif/webp/bmp）");
            }

            String fileName = generateChatFilePath(userId.replaceAll("[^a-zA-Z0-9]", "_"),
                    getFileExtension(file.getOriginalFilename()));
            uploadToMinio(fileName, file);

            String url = fileBaseUrl + "s/" + generateShortCode(fileName);

            // 生成缩略图并上传到MinIO
            String thumbnailUrl = null;
            try {
                byte[] thumbnailBytes = generateThumbnail(file.getBytes(), 200, 200);
                if (thumbnailBytes != null) {
                    String thumbnailFileName = generateThumbnailFilePath(userId.replaceAll("[^a-zA-Z0-9]", "_"),
                            UUID.randomUUID() + ".jpg");
                    minioClient.putObject(
                        PutObjectArgs.builder()
                            .bucket(minioConfig.getBucketName())
                            .object(thumbnailFileName)
                            .stream(new ByteArrayInputStream(thumbnailBytes), thumbnailBytes.length, -1)
                            .contentType("image/jpeg")
                            .build()
                    );
                    thumbnailUrl = fileBaseUrl + "s/" + generateShortCode(thumbnailFileName);
                    log.info("缩略图生成成功: {}", thumbnailUrl);
                }
            } catch (Exception te) {
                log.warn("缩略图生成失败，不影响原图上传: {}", te.getMessage());
            }

            MsgContentDTO.ImageContent imageContent = MsgContentDTO.ImageContent.builder()
                    .url(url).size(file.getSize()).build();
            String contentJson = JSONUtil.toJsonStr(imageContent);

            log.info("用户{}上传图片消息成功，url={}, thumbnailUrl={}", userId, url, thumbnailUrl);
            MediaUploadResult result = new MediaUploadResult(url, contentJson, 4, file.getOriginalFilename(), file.getSize());
            result.setThumbnailUrl(thumbnailUrl);
            return WebBaseResponse.returnResultSuccess("上传成功", result);
        } catch (Exception e) {
            log.error("图片上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    /**
     * 上传语音消息文件
     * 返回 VoiceContent JSON，客户端以 format=2(VOICE_MSG) 发送
     * duration 参数由客户端传入（秒）
     */
    @PostMapping("/uploadVoice")
    public WebBaseResponse<MediaUploadResult> uploadVoice(
            @RequestParam("file") MultipartFile file,
            @RequestParam(defaultValue = "0") Integer duration) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) return WebBaseResponse.returnResultError("用户未登录或token无效");
            if (file.isEmpty()) return WebBaseResponse.returnResultError("文件不能为空");
            if (file.getSize() > chatFileMaxSize) return WebBaseResponse.returnResultError(
                    "文件大小不能超过" + (chatFileMaxSize / 1024 / 1024) + "MB");

            String contentType = file.getContentType();
            if (!isAudioFile(contentType)) {
                return WebBaseResponse.returnResultError("只支持音频格式（mp3/aac/ogg/wav/amr）");
            }

            String fileName = generateChatFilePath(userId.replaceAll("[^a-zA-Z0-9]", "_"),
                    getFileExtension(file.getOriginalFilename()));
            uploadToMinio(fileName, file);

            String url = fileBaseUrl + "s/" + generateShortCode(fileName);
            MsgContentDTO.VoiceContent voiceContent = MsgContentDTO.VoiceContent.builder()
                    .url(url).duration(duration).size(file.getSize()).build();
            String contentJson = JSONUtil.toJsonStr(voiceContent);

            log.info("用户{}上传语音消息成功，url={}, duration={}s", userId, url, duration);
            return WebBaseResponse.returnResultSuccess("上传成功",
                    new MediaUploadResult(url, contentJson, 2, file.getOriginalFilename(), file.getSize()));
        } catch (Exception e) {
            log.error("语音上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    /**
     * 上传视频消息文件
     * 返回 VideoContent JSON，客户端以 format=5(VIDEO_MSG) 发送
     * duration 参数由客户端传入（秒）
     */
    @PostMapping("/uploadVideo")
    public WebBaseResponse<MediaUploadResult> uploadVideo(
            @RequestParam("file") MultipartFile file,
            @RequestParam(defaultValue = "0") Integer duration) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) return WebBaseResponse.returnResultError("用户未登录或token无效");
            if (file.isEmpty()) return WebBaseResponse.returnResultError("文件不能为空");

            long videoMaxSize = 200 * 1024 * 1024L; // 视频最大200MB
            if (file.getSize() > videoMaxSize) return WebBaseResponse.returnResultError("视频文件不能超过200MB");

            String contentType = file.getContentType();
            if (!isVideoFile(contentType)) {
                return WebBaseResponse.returnResultError("只支持视频格式（mp4/avi/mov/mkv/flv）");
            }

            String fileName = generateChatFilePath(userId.replaceAll("[^a-zA-Z0-9]", "_"),
                    getFileExtension(file.getOriginalFilename()));
            uploadToMinio(fileName, file);

            String url = fileBaseUrl + "s/" + generateShortCode(fileName);
            MsgContentDTO.VideoContent videoContent = MsgContentDTO.VideoContent.builder()
                    .url(url).duration(duration).size(file.getSize()).build();
            String contentJson = JSONUtil.toJsonStr(videoContent);

            log.info("用户{}上传视频消息成功，url={}, duration={}s", userId, url, duration);
            return WebBaseResponse.returnResultSuccess("上传成功",
                    new MediaUploadResult(url, contentJson, 5, file.getOriginalFilename(), file.getSize()));
        } catch (Exception e) {
            log.error("视频上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    /**
     * 上传普通文件消息
     * 返回 FileContent JSON，客户端以 format=6(FILE_MSG) 发送
     */
    @PostMapping("/uploadFile")
    public WebBaseResponse<MediaUploadResult> uploadFile(
            @RequestParam("file") MultipartFile file) {
        try {
            String userId = getCurrentUserIdWithValidation();
            if (userId == null) return WebBaseResponse.returnResultError("用户未登录或token无效");
            if (file.isEmpty()) return WebBaseResponse.returnResultError("文件不能为空");

            long fileMaxSize = 100 * 1024 * 1024L; // 普通文件最大100MB
            if (file.getSize() > fileMaxSize) return WebBaseResponse.returnResultError("文件大小不能超过100MB");

            String originalFilename = file.getOriginalFilename();
            String fileExtension = getFileExtension(originalFilename);
            String ext = fileExtension.startsWith(".") ? fileExtension.substring(1) : fileExtension;
            String fileName = generateChatFilePath(userId.replaceAll("[^a-zA-Z0-9]", "_"), fileExtension);
            uploadToMinio(fileName, file);

            String url = fileBaseUrl + "s/" + generateShortCode(fileName);
            MsgContentDTO.FileContent fileContent = MsgContentDTO.FileContent.builder()
                    .url(url).name(originalFilename).size(file.getSize()).ext(ext).build();
            String contentJson = JSONUtil.toJsonStr(fileContent);

            log.info("用户{}上传文件消息成功，url={}, name={}", userId, url, originalFilename);
            return WebBaseResponse.returnResultSuccess("上传成功",
                    new MediaUploadResult(url, contentJson, 6, originalFilename, file.getSize()));
        } catch (Exception e) {
            log.error("文件上传失败", e);
            return WebBaseResponse.returnResultError("上传失败：，请稍后重试");
        }
    }

    /**
     * 生成文件存储路径
     */
    private String generateFilePath(String cleanUserId, FileBusinessType fileBusinessType, String fileExtension) {
        return cleanUserId + "/" + fileBusinessType.getPath() + "/" + UUID.randomUUID() + fileExtension;
    }

    /**
     * 生成缩略图存储路径（存储到thumbnails/前缀路径）
     */
    private String generateThumbnailFilePath(String cleanUserId, String suffix) {
        return cleanUserId + "/chat/thumbnails/" + suffix;
    }

    /**
     * 生成缩略图（按比例压缩到指定最大尺寸）
     * @param imageBytes 原始图片字节数组
     * @param maxWidth 最大宽度
     * @param maxHeight 最大高度
     * @return 缩略图字节数组，如果不需要缩放则返回null
     */
    private byte[] generateThumbnail(byte[] imageBytes, int maxWidth, int maxHeight) {
        try {
            BufferedImage originalImage = ImageIO.read(new ByteArrayInputStream(imageBytes));
            if (originalImage == null) {
                log.warn("无法解析图片，跳过缩略图生成");
                return null;
            }
            int width = originalImage.getWidth();
            int height = originalImage.getHeight();
            double scale = Math.min((double) maxWidth / width, (double) maxHeight / height);
            if (scale >= 1.0) return null; // 不需要缩放

            int newWidth = (int) (width * scale);
            int newHeight = (int) (height * scale);
            BufferedImage thumbnail = new BufferedImage(newWidth, newHeight, BufferedImage.TYPE_INT_ARGB);
            Graphics2D g = thumbnail.createGraphics();
            g.drawImage(originalImage.getScaledInstance(newWidth, newHeight, java.awt.Image.SCALE_SMOOTH), 0, 0, null);
            g.dispose();

            ByteArrayOutputStream baos = new ByteArrayOutputStream();
            // 使用PNG格式保留透明通道
            ImageIO.write(thumbnail, "png", baos);
            return baos.toByteArray();
        } catch (Exception e) {
            log.warn("缩略图生成异常: {}", e.getMessage());
            return null;
        }
    }

    /**
     * 生成聊天文件存储路径（统一存储到chat目录）
     */
    private String generateChatFilePath(String cleanUserId, String fileExtension) {
        return cleanUserId + "/chat/" + UUID.randomUUID() + fileExtension;
    }

    /**
     * 上传文件到MinIO（通用方法）
     */
    private void uploadToMinio(String objectName, MultipartFile file) throws Exception {
        minioClient.putObject(
            PutObjectArgs.builder()
                .bucket(minioConfig.getBucketName())
                .object(objectName)
                .stream(file.getInputStream(), file.getSize(), -1)
                .contentType(file.getContentType() != null ? file.getContentType() : "application/octet-stream")
                .build()
        );
    }

    /**
     * 检查是否为图片文件
     */
    private boolean isImageFile(String contentType) {
        if (contentType == null) return false;
        String lower = contentType.toLowerCase();
        if (!lower.startsWith("image/")) return false;
        log.debug("图片格式验证通过：{}", contentType);
        return true;
    }

    /**
     * 检查是否为音频文件
     */
    private boolean isAudioFile(String contentType) {
        if (contentType == null) return false;
        String lower = contentType.toLowerCase();
        return lower.startsWith("audio/")
                || lower.contains("mp3")
                || lower.contains("ogg")
                || lower.contains("wav")
                || lower.contains("amr")
                || lower.contains("aac")
                || lower.contains("m4a");
    }

    /**
     * 检查是否为视频文件
     */
    private boolean isVideoFile(String contentType) {
        if (contentType == null) return false;
        String lower = contentType.toLowerCase();
        return lower.startsWith("video/")
                || lower.contains("mp4")
                || lower.contains("avi")
                || lower.contains("mov")
                || lower.contains("mkv")
                || lower.contains("flv")
                || lower.contains("wmv")
                || lower.contains("m4v");
    }

    /**
     * 获取文件扩展名
     */
    private String getFileExtension(String filename) {
        if (filename == null) return ".jpg";
        int lastDotIndex = filename.lastIndexOf('.');
        return lastDotIndex > 0 ? filename.substring(lastDotIndex) : ".jpg";
    }
    
    /**
     * 生成短码（实际就是Base64编码，但URL中看起来像短码）
     */
    private String generateShortCode(String filePath) {
        return java.util.Base64.getEncoder().encodeToString(filePath.getBytes());
    }
    
    /**
     * 获取文件内容的通用方法
     */
    private ResponseEntity<byte[]> getFileContent(String filePath) {
        try {
            // 从MinIO获取文件流
            InputStream inputStream = minioClient.getObject(
                GetObjectArgs.builder()
                    .bucket(minioConfig.getBucketName())
                    .object(filePath)
                    .build()
            );
            
            // 读取文件内容
            byte[] fileBytes = StreamUtils.copyToByteArray(inputStream);
            inputStream.close();
            
            // 设置响应头
            HttpHeaders headers = new HttpHeaders();
            String contentType = getContentTypeByExtension(filePath);
            headers.set("Content-Type", contentType);
            headers.set("Cache-Control", "public, max-age=86400"); // 缓存1天
            headers.set("ETag", "\"" + filePath.hashCode() + "\"");
            headers.set("Access-Control-Allow-Origin", "*");
            
            log.info("文件访问成功，文件路径：{}，大小：{} bytes", filePath, fileBytes.length);
            return ResponseEntity.ok().headers(headers).body(fileBytes);
            
        } catch (Exception e) {
            log.error("文件访问失败，filePath：{}", filePath, e);
            return ResponseEntity.notFound().build();
        }
    }

    /**
     * 媒体消息上传结果（分类型上传接口返回）
     *
     * contentJson 可直接作为消息的 msgContent 字段值发送
     * msgFormat 对应 MsgFormatEnum 中的 code
     */
    public static class MediaUploadResult {
        /** 文件访问 URL */
        private String url;
        /** 缩略图URL（仅图片上传时生成） */
        private String thumbnailUrl;
        /** 已序列化的消息内容 JSON，客户端直接用于 msgContent */
        private String contentJson;
        /** 建议的消息格式 (MsgFormatEnum.code): 2=语音, 4=图片, 5=视频, 6=文件 */
        private int msgFormat;
        /** 原始文件名 */
        private String fileName;
        /** 文件大小（字节） */
        private long fileSize;

        public MediaUploadResult() {}

        public MediaUploadResult(String url, String contentJson, int msgFormat, String fileName, long fileSize) {
            this.url = url;
            this.contentJson = contentJson;
            this.msgFormat = msgFormat;
            this.fileName = fileName;
            this.fileSize = fileSize;
        }

        public String getUrl() { return url; }
        public void setUrl(String url) { this.url = url; }
        public String getThumbnailUrl() { return thumbnailUrl; }
        public void setThumbnailUrl(String thumbnailUrl) { this.thumbnailUrl = thumbnailUrl; }
        public String getContentJson() { return contentJson; }
        public void setContentJson(String contentJson) { this.contentJson = contentJson; }
        public int getMsgFormat() { return msgFormat; }
        public void setMsgFormat(int msgFormat) { this.msgFormat = msgFormat; }
        public String getFileName() { return fileName; }
        public void setFileName(String fileName) { this.fileName = fileName; }
        public long getFileSize() { return fileSize; }
        public void setFileSize(long fileSize) { this.fileSize = fileSize; }
    }

    /**
     * 文件上传结果
     */
    public static class FileUploadResult {
        private String url;

        public FileUploadResult() {}

        public FileUploadResult(String url) {
            this.url = url;
        }

        public String getUrl() {
            return url;
        }

        public void setUrl(String url) {
            this.url = url;
        }
    }

    /**
     * 头像上传结果（已废弃，保留兼容性）
     */
    @Deprecated
    public static class AvatarUploadResult {
        private boolean success;
        private String message;
        private String avatarUrl;

        public static AvatarUploadResult success(String avatarUrl) {
            AvatarUploadResult result = new AvatarUploadResult();
            result.success = true;
            result.message = "上传成功";
            result.avatarUrl = avatarUrl;
            return result;
        }

        public static AvatarUploadResult error(String message) {
            AvatarUploadResult result = new AvatarUploadResult();
            result.success = false;
            result.message = message;
            return result;
        }

        // getters and setters
        public boolean isSuccess() { return success; }
        public void setSuccess(boolean success) { this.success = success; }
        public String getMessage() { return message; }
        public void setMessage(String message) { this.message = message; }
        public String getAvatarUrl() { return avatarUrl; }
        public void setAvatarUrl(String avatarUrl) { this.avatarUrl = avatarUrl; }
    }
}
