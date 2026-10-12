package com.xzll.social.controller;

import com.xzll.common.controller.BaseController;
import com.xzll.common.pojo.base.WebBaseResponse;
import com.xzll.social.service.FileService;
import jakarta.annotation.Resource;
import lombok.extern.slf4j.Slf4j;
import org.springframework.web.bind.annotation.*;
import org.springframework.web.multipart.MultipartFile;

/**
 * @Author: hzz
 * @Date: 2026-03-28
 * @Description: 文件上传控制器（图片/视频/语音）
 */
@Slf4j
@RestController
@RequestMapping("/social/file")
@CrossOrigin
public class FileController extends BaseController {

    @Resource
    private FileService fileService;

    /**
     * 上传文件（图片/视频/语音）
     *
     * @param file 文件
     * @param type 文件类型：image/video/voice
     * @return 文件访问URL
     */
    @PostMapping("/upload")
    public WebBaseResponse<String> uploadFile(
            @RequestParam("file") MultipartFile file,
            @RequestParam(value = "type", defaultValue = "image") String type) {
        String currentUserId = getCurrentUserIdWithValidation();
        if (currentUserId == null) {
            return WebBaseResponse.returnResultError("用户未登录或token无效");
        }

        log.info("[上传文件] userId={}, type={}, originalFilename={}, size={}",
                currentUserId, type, file.getOriginalFilename(), file.getSize());

        try {
            if (file.isEmpty()) {
                return WebBaseResponse.returnResultError("上传文件不能为空");
            }

            String fileUrl = fileService.uploadFile(file, type);
            if (fileUrl != null) {
                return WebBaseResponse.returnResultSuccess(fileUrl);
            }
            return WebBaseResponse.returnResultError("上传文件失败");
        } catch (Exception e) {
            log.error("[上传文件] 上传文件失败, userId={}, type={}", currentUserId, type, e);
            return WebBaseResponse.returnResultError("上传文件失败：" + e.getMessage());
        }
    }
}
