package com.xzll.common.pojo.dto;

import lombok.AllArgsConstructor;
import lombok.Builder;
import lombok.Data;
import lombok.NoArgsConstructor;

/**
 * 消息内容 DTO 定义
 *
 * 约定：消息内容 (msgContent) 对于非文本消息均使用 JSON 字符串存储，具体结构由消息格式决定。
 *
 * MsgFormatEnum 枚举值对应关系：
 *  1 - TEXT_MSG    : 纯文本，msgContent 直接为文本字符串
 *  2 - VOICE_MSG   : 语音消息，msgContent = VoiceContent JSON
 *  3 - LOCATION_MSG: 地理位置，msgContent = LocationContent JSON
 *  4 - IMAGE_MSG   : 图片消息，msgContent = ImageContent JSON
 *  5 - VIDEO_MSG   : 视频消息，msgContent = VideoContent JSON
 *  6 - FILE_MSG    : 文件消息，msgContent = FileContent JSON
 *  7 - EMOJI_MSG   : 表情消息，msgContent = EmojiContent JSON
 *  8 - LINK_MSG    : 链接消息，msgContent = LinkContent JSON
 *  9 - SYSTEM_MSG  : 系统消息，msgContent 为系统通知文本
 * 10 - RECALL_MSG  : 撤回消息，msgContent = RecallContent JSON
 *
 * @Author: hzz
 */
public class MsgContentDTO {

    /**
     * 语音消息内容（format=2）
     *
     * JSON 示例：
     * {"url":"https://host/s/xxx","duration":15,"size":102400}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class VoiceContent {
        /** 语音文件访问 URL */
        private String url;
        /** 语音时长（秒） */
        private Integer duration;
        /** 文件大小（字节） */
        private Long size;
    }

    /**
     * 地理位置消息内容（format=3）
     *
     * JSON 示例：
     * {"lat":39.90923,"lng":116.397428,"name":"天安门广场","address":"北京市东城区天安门广场","zoom":15}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class LocationContent {
        /** 纬度 */
        private Double lat;
        /** 经度 */
        private Double lng;
        /** 地点名称（可选） */
        private String name;
        /** 详细地址（可选） */
        private String address;
        /** 地图缩放级别（可选，默认15） */
        private Integer zoom;
    }

    /**
     * 图片消息内容（format=4）
     *
     * JSON 示例：
     * {"url":"https://host/s/xxx","width":1280,"height":720,"size":204800,"thumbnail":"https://host/s/yyy"}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class ImageContent {
        /** 图片访问 URL */
        private String url;
        /** 图片宽度（像素） */
        private Integer width;
        /** 图片高度（像素） */
        private Integer height;
        /** 文件大小（字节） */
        private Long size;
        /** 缩略图 URL（可选，大图时提供） */
        private String thumbnail;
    }

    /**
     * 视频消息内容（format=5）
     *
     * JSON 示例：
     * {"url":"https://host/s/xxx","duration":60,"thumbnail":"https://host/s/yyy","size":10485760,"width":1920,"height":1080}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class VideoContent {
        /** 视频文件访问 URL */
        private String url;
        /** 视频时长（秒） */
        private Integer duration;
        /** 视频封面缩略图 URL（可选） */
        private String thumbnail;
        /** 文件大小（字节） */
        private Long size;
        /** 视频宽度（像素，可选） */
        private Integer width;
        /** 视频高度（像素，可选） */
        private Integer height;
    }

    /**
     * 文件消息内容（format=6）
     *
     * JSON 示例：
     * {"url":"https://host/s/xxx","name":"report.pdf","size":1048576,"ext":"pdf"}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class FileContent {
        /** 文件访问 URL */
        private String url;
        /** 原始文件名 */
        private String name;
        /** 文件大小（字节） */
        private Long size;
        /** 文件扩展名（不含点，如 pdf、docx） */
        private String ext;
    }

    /**
     * 表情消息内容（format=7）
     *
     * JSON 示例：
     * {"emojiId":"001","packageId":"default","url":"https://host/emoji/default/001.gif"}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class EmojiContent {
        /** 表情 ID */
        private String emojiId;
        /** 表情包 ID（默认 default） */
        private String packageId;
        /** 表情图片 URL（可选，使用在线静态资源时提供） */
        private String url;
    }

    /**
     * 链接消息内容（format=8）
     *
     * JSON 示例：
     * {"url":"https://example.com","title":"示例网站","desc":"这是一个示例","thumbnail":"https://host/thumb.jpg"}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class LinkContent {
        /** 链接地址 */
        private String url;
        /** 链接标题 */
        private String title;
        /** 链接描述（可选） */
        private String desc;
        /** 链接缩略图 URL（可选） */
        private String thumbnail;
    }

    /**
     * 撤回消息内容（format=10）
     *
     * JSON 示例：
     * {"targetMsgId":"123456789","tip":"对方撤回了一条消息"}
     */
    @Data
    @Builder
    @NoArgsConstructor
    @AllArgsConstructor
    public static class RecallContent {
        /** 被撤回的消息 ID */
        private String targetMsgId;
        /** 撤回提示文本（可选） */
        private String tip;
    }
}
