package com.planblindbox.mod.auth;

import com.planblindbox.mod.domain.BadRequest;
import java.time.LocalDate;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

@Service
public class AuthService {
    public record Profile(long userId,String username,String email,String gender,String avatar,LocalDate birthday) {}
    private final UserRepository users;
    public AuthService(UserRepository users) { this.users = users; }
    public static Profile profile(UserRepository.User u) {
        return new Profile(u.id(),u.username(),u.email(),u.gender(),u.avatar(),u.birthday());
    }
    public Profile me(long id) {return profile(require(id));}
    public UserRepository.User require(long id) {
        UserRepository.User user=users.byId(id);
        if(user==null || !"ACTIVE".equals(user.status())) throw new ResponseStatusException(HttpStatus.UNAUTHORIZED,"登录状态失效");
        return user;
    }
    @Transactional public Profile update(long id,String name,String gender,LocalDate birthday) {
        require(id);
        name=PasswordRules.username(name);gender=PasswordRules.gender(gender);
        if(birthday!=null && birthday.isAfter(LocalDate.now())) throw new BadRequest("生日不能晚于今天");
        users.update(id,name,gender,birthday);
        return me(id);
    }
    @Transactional public void logout(long id){require(id);users.revoke(id);}
}
